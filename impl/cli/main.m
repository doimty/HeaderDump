#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#import "HDumpFiles.h"
#import "HDumpModel.h"
#import "HDumpProcess.h"
#import "HDumpStatic.h"
#import "HDumpRuntime.h"
#include <fcntl.h>
#include <mach-o/loader.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>
#include <spawn.h>
#include <signal.h>
#include <mach-o/dyld.h>
extern char **environ;

static BOOL HDUsage(void) {
    return fprintf(stderr,"HeaderDump %s\n"
        "usage: hdump list apps [--json]\n"
        "       hdump list system [--json]\n"
        "       hdump list images <bundle-id|path> [--json]\n"
        "       hdump dump --mode runtime|ipsw <target> [-o DIR] [--image NAME] [--zip] [--decrypt]\n"
        "       hdump version\n"
        "       --decrypt: experimental FairPlay decryption for encrypted ipsw input; quit the target first\n",HD_VERSION)>=0 && fflush(stderr)==0 && !ferror(stderr);
}
static int HDFail(NSError *error) {
    NSString *line=HDProtocolText(error.localizedDescription?:@"Unknown error");
    fprintf(HDStatusStream(),"ERR %s\n",line.UTF8String?:"Unknown error");return error.code>0&&error.code<256?(int)error.code:70;
}
static int HDListResult(NSError *error) {
    // List runs directly, without HDSupervise/HDWait to consume the installed
    // signal handler's state. An explicit interruption must not become success
    // or an unrelated discovery/write error, including a simultaneous EPIPE.
    if(HDInterrupted())return HDFail(HDError(HDInterruptionStatus(),@"List interrupted."));
    if(error.code==141)return 0; // An early-closing list reader is expected.
    return error?HDFail(error):0;
}
static BOOL HDPrintJSON(id object,NSError **error) {
    NSData *data=[NSJSONSerialization dataWithJSONObject:object options:NSJSONWritingPrettyPrinted|NSJSONWritingSortedKeys error:error];
    if(!data)return NO;
    if(HDInterrupted()){if(error)*error=HDError(HDInterruptionStatus(),@"List interrupted.");return NO;}
    BOOL ok=fwrite(data.bytes,1,data.length,stdout)==data.length && fputc('\n',stdout)!=EOF && fflush(stdout)==0;
    if(!ok && error)*error=HDError(errno==EPIPE?141:74,@"Cannot write JSON output.");return ok;
}
static NSDictionary *HDAppJSON(HDumpApp *app) {
    return @{@"bundleID":app.bundleID,@"name":app.name,@"version":app.version,@"path":app.path,@"executable":app.executable,@"encrypted":app.encrypted?:NSNull.null};
}
static NSDictionary *HDImageJSON(HDumpImage *image) {
    // A cache/install name need not have a standalone file. A missing/changed
    // disk image or an install name alone cannot establish that cryptid is zero.
    uint32_t crypt=0;
    BOOL known=HDInspectMachO(image.path,NULL,&crypt,NULL);
    return @{@"name":image.name,@"path":image.path,@"kind":image.kind,@"executable":image.hostExecutable?:image.path,@"encrypted":known?(crypt!=0?@YES:@NO):NSNull.null,@"cryptid":known?@(crypt):NSNull.null};
}
static const char *HDEncryptionLabel(id encrypted) {
    return [encrypted isKindOfClass:NSNumber.class]?([encrypted boolValue]?"encrypted":"clear"):"unknown";
}
static NSString *HDEnclosingApp(NSString *path) {
    NSString *p=path;while(p.length>1){if([p.pathExtension.lowercaseString isEqualToString:@"app"])return p;p=p.stringByDeletingLastPathComponent;}return nil;
}
static NSArray<HDumpImage *> *HDTargetImages(NSString *target,BOOL *cache,NSError **error) {
    *cache=NO;
    NSError *appError=nil;HDumpApp *app=HDResolveApp(target,&appError);
    if(HDInterrupted()){if(error)*error=HDError(HDInterruptionStatus(),@"Image discovery interrupted.");return nil;}
    if(app)return HDImagesForApp(app,error);
    NSString *path=target;
    if([path.pathExtension.lowercaseString isEqualToString:@"framework"] || [path.pathExtension.lowercaseString isEqualToString:@"appex"]){
        NSString *bundle=path;
        path=HDExecutableForBundle(HDHostPath(bundle));
        if(!path && [bundle.pathExtension.lowercaseString isEqualToString:@"framework"])
            path=[bundle stringByAppendingPathComponent:HDImageNameFromFrameworkPath(HDHostPath(bundle))];
        if(!path){if(error)*error=HDError(66,@"Bundle has no readable executable.");return nil;}
    }
    BOOL disk=HDIsMachO(path);uint32_t type=0;
    if(disk)HDInspectMachO(path,&type,NULL,NULL);
    if(!disk){
        path=HDResolveSharedCacheImage(path,error);
        if(!path){if(error && !*error)*error=appError && appError.code!=66?appError:HDError(66,[NSString stringWithFormat:@"No application, Mach-O, or shared-cache image matches '%@'.",target]);return nil;}
        // A name from the system inventory can also identify a real on-disk Mach-O.
        // Decide after resolution so static mode does not send disk-only dylibs to the DSC.
        disk=HDIsMachO(path);*cache=!disk;
        if(disk)HDInspectMachO(path,&type,NULL,NULL);
    }
    HDumpImage *image=[HDumpImage new];image.path=HDRealPath(HDHostPath(path));image.name=HDImageBaseName(path);image.kind=*cache?@"shared-cache":(type==MH_EXECUTE?@"main":@"dylib");
    if(type==MH_EXECUTE)image.hostExecutable=image.path;
    else if(disk){
        NSString *container=HDEnclosingApp(path);
        HDumpApp *owner=container?HDResolveApp(container,NULL):nil;
        if(owner){NSArray *owned=HDImagesForApp(owner,error);if(!owned)return nil;for(HDumpImage *candidate in owned)if([candidate.path isEqualToString:image.path]){image.hostExecutable=candidate.hostExecutable;break;}}
    }
    return @[image];
}
// Supervisor and re-exec'd worker must derive identical job tokens.
static NSString *hdJobSeed;
static NSArray<NSDictionary *> *HDJobs(NSArray<HDumpImage *> *images,NSString *output,NSMutableArray<NSDictionary *> *requests) {
    NSMutableArray *jobs=[NSMutableArray array];NSMutableDictionary *byHost=[NSMutableDictionary dictionary];NSUInteger index=0;
    for(HDumpImage *image in images){
        NSString *leaf=[NSString stringWithFormat:@"%03lu-%@",(unsigned long)index++,HDSafeName(image.name)];
        NSDictionary *request=@{@"path":image.path,@"output":[output stringByAppendingPathComponent:leaf]};[requests addObject:request];
        if(!image.hostExecutable)continue;
        NSMutableDictionary *job=byHost[image.hostExecutable];
        if(!job){
            job=[@{@"executable":image.hostExecutable,@"session":[output stringByAppendingPathComponent:[NSString stringWithFormat:@".hdump-%03lu",(unsigned long)jobs.count]],@"token":[NSString stringWithFormat:@"%@-%03lu",hdJobSeed,(unsigned long)jobs.count],@"requests":[NSMutableArray array]} mutableCopy];
            byHost[image.hostExecutable]=job;[jobs addObject:job];
        }
        [job[@"requests"] addObject:request];
    }
    NSUInteger base=0;for(NSMutableDictionary *job in jobs){job[@"base"]=@(base);job[@"total"]=@(images.count);base+=[job[@"requests"] count];}
    return jobs;
}
static NSError *HDInjectedFailureDetails(NSDictionary *job);
static NSError *HDInjectedMissingCompletion(NSDictionary *job,NSString *path,NSError *fallback) {
    // Do not follow a dangling symlink and relabel an unsafe JSON input as an
    // absent result. Keep parse, permissions and other I/O diagnostics intact.
    struct stat st;
    if(lstat(path.fileSystemRepresentation,&st)==0 || errno!=ENOENT)return fallback;
    return HDError(70,[NSString stringWithFormat:@"%@ exited without a runtime completion record; the injected dump did not run or the app crashed during launch. Check the device crash log and confirm that the CLI and runtime come from the same deb.",job[@"executable"].lastPathComponent?:@"Application"]);
}
static BOOL HDInjectedResults(NSDictionary *job,NSMutableArray *results,NSError **error) {
    NSString *session=HDHostPath(job[@"session"]);
    NSError *terminal=HDRuntimeTerminalError(session,job[@"token"]);
    if(terminal){
        if(terminal.code==124)terminal=HDInjectedFailureDetails(job)?:terminal;
        else if(terminal.code==70)terminal=HDInjectedMissingCompletion(job,[session stringByAppendingPathComponent:@".terminal"],terminal);
        if(error)*error=terminal;return NO;
    }
    NSString *markerPath=[session stringByAppendingPathComponent:@"done.json"];
    NSError *markerError=nil;
    id marker=HDReadJSONWithLimit(markerPath,1024u*1024u,&markerError);
    if(!marker){
        if(error)*error=HDInjectedMissingCompletion(job,markerPath,markerError);
        return NO;
    }
    id summary=HDReadJSONWithLimit([session stringByAppendingPathComponent:@"summary.json"],HD_JSON_SUMMARY_LIMIT,error);
    if(!summary)return NO;
    if(![marker isKindOfClass:NSDictionary.class] || ![summary isKindOfClass:NSDictionary.class] || ![marker[@"token"] isEqual:job[@"token"]] || ![summary[@"token"] isEqual:job[@"token"]]){
        if(error)*error=HDError(70,@"Injected runtime exited without a valid completion marker. Check Dopamine's injection hook and library signature.");return NO;
    }
    if(HDRuntimeCompletionMatches(marker,summary,job[@"token"],NO)){
        if(error)*error=HDRuntimeSummaryError(summary);return NO;
    }
    if(!HDRuntimeCompletionMatches(marker,summary,job[@"token"],YES) || ![summary[@"images"] isKindOfClass:NSArray.class] || [summary[@"images"] count]!=[job[@"requests"] count]){if(error)*error=HDError(70,@"Runtime completion state or image count does not match the request.");return NO;}
    for(NSUInteger i=0;i<[job[@"requests"] count];i++){
        NSDictionary *request=job[@"requests"][i];id image=summary[@"images"][i];
        if(![image isKindOfClass:NSDictionary.class] || ![image[@"requestedPath"] isEqual:request[@"path"]]){
            if(error)*error=HDError(70,@"Runtime summary does not match the requested image plan.");return NO;
        }
        NSArray<NSString *> *files=HDRuntimeHeaderFiles(image,error);if(!files)return NO;
        int directory=open(HDHostPath(request[@"output"]).fileSystemRepresentation,O_RDONLY|O_DIRECTORY|O_CLOEXEC|O_NOFOLLOW);
        if(directory<0){if(error)*error=HDError(74,@"Runtime output directory is missing or inaccessible.");return NO;}
        BOOL valid=YES;
        for(NSString *file in files){
            struct stat st;
            if(fstatat(directory,[file fileSystemRepresentation],&st,AT_SYMLINK_NOFOLLOW)!=0 || !S_ISREG(st.st_mode) || st.st_size<=0 || st.st_uid!=HD_MOBILE_UID || st.st_gid!=HD_MOBILE_GID){valid=NO;break;}
        }
        close(directory);
        if(!valid){if(error)*error=HDError(74,@"Runtime header manifest references a missing, empty, unsafe, or incorrectly owned file.");return NO;}
    }
    [results addObjectsFromArray:summary[@"images"]];return YES;
}
static NSError *HDInjectedFailureDetails(NSDictionary *job){
    NSString *session=HDHostPath(job[@"session"]);
    NSError *terminal=HDRuntimeTerminalError(session,job[@"token"]);
    if(terminal && terminal.code!=124)return nil;
    id marker=HDReadJSONWithLimit([session stringByAppendingPathComponent:@"done.json"],1024u*1024u,NULL);
    if(![marker isKindOfClass:NSDictionary.class] || ![marker[@"token"] isEqual:job[@"token"]])return terminal;
    id summary=HDReadJSONWithLimit([session stringByAppendingPathComponent:@"summary.json"],HD_JSON_SUMMARY_LIMIT,NULL);
    if(!HDRuntimeCompletionMatches(marker,summary,job[@"token"],NO) || ![summary[@"error"] isKindOfClass:NSString.class] || ![summary[@"error"] length])return terminal;
    NSError *details=HDRuntimeSummaryError(summary);
    return terminal && details.code!=124?terminal:details;
}
static void HDReportRuntimeWarnings(NSArray *results){
    NSUInteger count=0;
    for(id result in results){
        if(![result isKindOfClass:NSDictionary.class] || ![result[@"warnings"] isKindOfClass:NSArray.class])continue;
        for(id warning in result[@"warnings"]){
            if(![warning isKindOfClass:NSString.class])continue;
            if(count++>=32){fprintf(HDStatusStream(),"WARN Further runtime metadata warnings are recorded in summary.json\n");return;}
            fprintf(HDStatusStream(),"WARN %s: %s\n",HDProtocolText([result[@"image"] isKindOfClass:NSString.class]?[result[@"image"] lastPathComponent]:@"runtime").UTF8String,HDProtocolText(warning).UTF8String);
        }
    }
}
static int HDDumpWorker(NSString *mode,NSString *target,NSString *output,NSMutableArray *requests,NSArray *jobs,NSString *cachePath,NSString *searchPath,BOOL zip,BOOL decrypt,int channel) {
    NSError *error=nil;
    if(!HDSetMobileCredentials(&error))return HDFail(error);
    NSString *view=HDHostPath(output);
    if([mode isEqualToString:@"ipsw"] && !cachePath){if(!HDPrepareStaticRequests(requests,output,NO,decrypt,&error))return HDFail(error);}
    else if(!HDPrepareOutputDirectory(view,&error))return HDFail(error);
    NSMutableArray *results=[NSMutableArray array],*skipped=[NSMutableArray array];
    if([mode isEqualToString:@"ipsw"]){
        NSString *tool=HDLocateIPSW(searchPath);
        if(!tool)return HDFail(HDError(69,@"ipsw is unavailable. Install an iOS ipsw on PATH or build the pinned helper; see docs/IPSW.md."));
        if(!HDStaticDump(tool,requests,cachePath,&error))return HDFail(error);
        [results addObject:@{@"tool":HDRealPath(tool),@"images":requests}];
    }else if(jobs.count){
        for(NSUInteger i=0;i<jobs.count;i++){
            NSDictionary *job=jobs[i];
            NSString *session=HDHostPath(job[@"session"]);NSError *failure=nil;
            if(![NSFileManager.defaultManager createDirectoryAtPath:session withIntermediateDirectories:NO attributes:@{NSFilePosixPermissions:@0700} error:&failure])
                return HDFail(HDError(73,[NSString stringWithFormat:@"Cannot create runtime session directory %@: %@",session,failure.localizedDescription?:@"Creation failed."]));
            HDSetProgress([job[@"base"] unsignedIntegerValue],requests.count,[job[@"executable"] lastPathComponent]);
            BOOL launched=HDRequestInjectedJob(channel,i,job,&error);
            NSError *collectionError=nil;
            BOOL collected=HDCollectContainerOutput(job,&collectionError);
            if(!collected){
                // The immutable timeout record is collected before headers.
                // An incomplete image copy must not reclassify it as I/O 74.
                NSError *terminal=HDRuntimeTerminalError(session,job[@"token"]);
                if(HDInterrupted())return HDFail(HDError(HDInterruptionStatus(),@"Export interrupted."));
                if(terminal.code==124 && (launched || error.code==70 || error.code==124))
                    return HDFail(HDError(124,[NSString stringWithFormat:@"%@; output collection also failed: %@",terminal.localizedDescription,collectionError.localizedDescription?:@"Cannot collect injected output."]));
                // Collection is best-effort after a fatal launch/IPC failure.
                // Preserve timeout/signal/plan status instead of replacing it
                // with a secondary missing or partially written container file.
                if(!launched && error && !HDInjectionFailureMaySkipExtension(error))
                    return HDFail(HDError(error.code,[NSString stringWithFormat:@"%@; output collection also failed: %@",error.localizedDescription,collectionError.localizedDescription?:@"Cannot collect injected output."]));
                return HDFail(collectionError?:HDError(74,@"Cannot collect injected output."));
            }
            if(!launched){
                // Read a finished runtime's failure as mobile. Timeout exits
                // directly with 124 even when publishing its diagnostic fails;
                // only a matching timeout record may refine that status.
                if(error.code==70 || error.code==124){
                    NSError *details=HDInjectedFailureDetails(job);
                    if(details && (error.code==70 || details.code==124))error=details;
                }
                // Only explicit platform launch refusal is partial success. Plan/IPC,
                // filesystem, runtime and manifest failures must remain fatal.
                if(!HDInjectionFailureMaySkipExtension(error) || [job[@"executable"] rangeOfString:@".appex/"].location==NSNotFound)return HDFail(error);
                fprintf(HDStatusStream(),"WARN skipped extension %s: %s; --mode ipsw can dump extensions\n",HDProtocolText([job[@"executable"] lastPathComponent]).UTF8String,HDProtocolText(error.localizedDescription?:@"failed").UTF8String);fflush(HDStatusStream());
                [skipped addObject:@{@"executable":job[@"executable"],@"error":error.localizedDescription?:@"failed"}];error=nil;
            }else if(!HDInjectedResults(job,results,&error))return HDFail(error);
            HDSetProgress([job[@"base"] unsignedIntegerValue]+[job[@"requests"] count],requests.count,[job[@"executable"] lastPathComponent]);
        }
        if(!results.count)return HDFail(HDError(70,@"No image could be dumped."));
    }else{
        if(!HDIsolateRuntimeOutput(&error))return HDFail(error);
        NSArray *summaries=HDDumpImages(requests,^(NSUInteger done,NSUInteger total,NSString *item){HDSetProgress(done,total,item);},&error);
        if(!summaries)return HDFail(error);[results addObjectsFromArray:summaries];
    }
    if(!HDRequestFinalization(channel,&error))return HDFail(error);
    if([mode isEqualToString:@"runtime"])HDReportRuntimeWarnings(results);
    NSMutableDictionary *summary=[@{@"version":@HD_VERSION,@"mode":mode,@"target":target,@"output":HDRealPath(view),@"images":results,@"ok":@YES} mutableCopy];
    if(skipped.count)summary[@"skipped"]=skipped;
    if(!HDWriteJSON(summary,[view stringByAppendingPathComponent:@"summary.json"],&error))return HDFail(error);
    if(zip){
        NSString *archive=nil;
        if(!HDWriteZipForDirectory(view,&archive,^BOOL{return HDInterrupted();},&error))
            return HDFail(HDInterrupted()?HDError(HDInterruptionStatus(),error.localizedDescription):error);
        fprintf(HDStatusStream(),"ARCHIVE %s\n",HDProtocolText(archive).UTF8String);
    }
    FILE *status=HDStatusStream();
    if(fprintf(status,"OK %s\n",HDProtocolText(HDRealPath(view)).UTF8String)<0 || fflush(status)!=0 || ferror(status))
        return HDFail(HDError(74,@"Exported files were retained, but the status output could not be written."));
    return 0;
}
static int HDMain(int argc,const char *argv[]) {
    // Only mobile and root may use this setuid program. Preserve PATH solely for an unprivileged ipsw lookup.
    if(getuid()!=0 && getuid()!=HD_MOBILE_UID)return HDFail(HDError(77,@"hdump is restricted to root and mobile."));
    NSString *searchPath=getenv("PATH")?@(getenv("PATH")):@"/usr/bin:/bin";
    HDInstallSignalHandlers();umask(022);
    if(argc==2 && strcmp(argv[1],"version")==0){
        if(printf("hdump %s\n",HD_VERSION)<0 || fflush(stdout)!=0 || ferror(stdout))return HDFail(HDError(74,@"Cannot write version output."));return 0;
    }
    if(argc==2 && (strcmp(argv[1],"--help")==0 || strcmp(argv[1],"help")==0)){
        if(!HDUsage())return HDFail(HDError(74,@"Cannot write help output."));return 0;
    }
    if(argc<2){HDUsage();return HDFail(HDError(64,@"A command is required."));}
    NSString *command=@(argv[1]);NSError *error=nil;
    if([command isEqualToString:@"list"]){
        if(argc<3)return HDFail(HDError(64,@"list requires apps, system, or images."));
        NSString *what=@(argv[2]);NSMutableArray *pos=[NSMutableArray array];BOOL json=NO;
        for(int i=3;i<argc;i++){if(strcmp(argv[i],"--json")==0)json=YES;else if(argv[i][0]=='-')return HDFail(HDError(64,@"Unknown list option."));else [pos addObject:@(argv[i])];}
        // The app uses the same stdin socket for every command. A failed pipe
        // read requests cancellation even for lists; feed that request into the
        // existing interruption checks before collecting/formatting JSON.
        if(!HDMonitorCancellation(&error))return HDListResult(error);
        NSMutableArray *items=[NSMutableArray array];
        if([what isEqualToString:@"apps"] && !pos.count){
            NSArray *apps=HDInstalledApps(&error);if(!apps)return HDListResult(error?:HDError(70,@"Cannot discover installed applications."));
            for(HDumpApp *app in apps){if(HDInterrupted())return HDListResult(nil);[items addObject:HDAppJSON(app)];}
        }
        else if([what isEqualToString:@"system"] && !pos.count){
            NSArray *images=HDSystemImages(&error);if(!images)return HDListResult(error?:HDError(70,@"Cannot discover system images."));
            for(HDumpImage *image in images){if(HDInterrupted())return HDListResult(nil);[items addObject:HDImageJSON(image)];}
        }
        else if([what isEqualToString:@"images"] && pos.count==1){
            BOOL cache=NO;NSArray *images=HDTargetImages(pos[0],&cache,&error);if(!images)return HDListResult(error?:HDError(70,@"Cannot discover target images."));
            for(HDumpImage *image in images){if(HDInterrupted())return HDListResult(nil);[items addObject:HDImageJSON(image)];}
        }
        else return HDFail(HDError(64,@"Use list apps|system [--json] or list images <bundle-id|.app> [--json]."));
        if(HDInterrupted())return HDListResult(nil);
        if(!HDSetMobileCredentials(&error))return HDListResult(error);
        // A reader that quit early (hdump list ... | head) is not an error.
        if(json){if(!HDPrintJSON(items,&error))return HDListResult(error?:HDError(74,@"Cannot write JSON."));}
        else for(NSDictionary *item in items){
            if(HDInterrupted())return HDListResult(nil);
            int written;
            if(item[@"bundleID"])written=printf("%s\t%s\t%s\t%s\t%s\t%s\n",[HDProtocolText(item[@"bundleID"]) UTF8String],[HDProtocolText(item[@"name"]) UTF8String],[HDProtocolText(item[@"version"]) UTF8String],[HDProtocolText(item[@"path"]) UTF8String],[HDProtocolText(item[@"executable"]) UTF8String],HDEncryptionLabel(item[@"encrypted"]));
            else written=printf("%s\t%s\t%s\t%s\n",[HDProtocolText(item[@"kind"]) UTF8String],[HDProtocolText(item[@"name"]) UTF8String],[HDProtocolText(item[@"path"]) UTF8String],HDEncryptionLabel(item[@"encrypted"]));
            // Capture the failed row before formatting another one can replace
            // errno. In particular, retain EPIPE from an early-closing reader.
            if(written<0){int saved=errno;return HDListResult(HDError(saved==EPIPE?141:74,@"Cannot write list output."));}
        }
        if(fflush(stdout)!=0 || ferror(stdout)){int saved=errno;return HDListResult(HDError(saved==EPIPE?141:74,@"Cannot write list output."));}
        return HDListResult(nil);
    }
    if(![command isEqualToString:@"dump"]){HDUsage();return HDFail(HDError(64,@"Unknown command."));}
    NSString *mode=nil,*target=nil,*output=nil,*filter=nil,*launcher=@"auto";BOOL zip=NO,decrypt=NO,endOptions=NO;
    for(int i=2;i<argc;i++){
        NSString *arg=@(argv[i]);
        if(!endOptions && [arg isEqualToString:@"--"]){endOptions=YES;continue;}
        if(!endOptions && [arg isEqualToString:@"--zip"]){zip=YES;continue;}
        if(!endOptions && [arg isEqualToString:@"--decrypt"]){decrypt=YES;continue;}
        if(!endOptions && ([arg isEqualToString:@"--mode"]||[arg isEqualToString:@"-o"]||[arg isEqualToString:@"--image"]||[arg isEqualToString:@"--launcher"])){
            if(++i>=argc)return HDFail(HDError(64,[arg stringByAppendingString:@" requires a value."]));
            if([arg isEqualToString:@"--mode"])mode=@(argv[i]);else if([arg isEqualToString:@"-o"])output=@(argv[i]);else if([arg isEqualToString:@"--launcher"])launcher=@(argv[i]);else filter=@(argv[i]);continue;
        }
        if(!endOptions && [arg hasPrefix:@"-"])return HDFail(HDError(64,[NSString stringWithFormat:@"Unknown option %@.",arg]));
        if(target)return HDFail(HDError(64,@"Only one target may be specified."));target=arg;
    }
    if(![launcher isEqualToString:@"auto"] && ![launcher isEqualToString:@"spawn"] && ![launcher isEqualToString:@"fbs"])return HDFail(HDError(64,@"--launcher must be auto, spawn, or fbs."));
    if(!target.length || (! [mode isEqualToString:@"runtime"] && ![mode isEqualToString:@"ipsw"]))return HDFail(HDError(64,@"Specify dump --mode runtime|ipsw <target>."));
    // Target discovery can walk large application/system trees before the
    // supervisor starts. Subscribe now; the re-exec worker has no UI switch.
    if(!HDMonitorCancellation(&error))return HDFail(error);
    BOOL cache=NO;NSArray<HDumpImage *> *images=HDTargetImages(target,&cache,&error);
    if(HDInterrupted())return HDFail(HDError(HDInterruptionStatus(),@"Image discovery interrupted."));
    if(!images)return HDFail(error);
    if(filter){NSMutableArray *selected=[NSMutableArray array];for(HDumpImage *image in images)if([image.name isEqualToString:filter]||[image.path isEqualToString:filter]||[image.path.lastPathComponent isEqualToString:filter])[selected addObject:image];if(selected.count!=1)return HDFail(HDError(64,@"--image must match exactly one image name or full image path."));images=selected;}
    if(!images.count)return HDFail(HDError(66,@"Target contains no readable Mach-O images."));
    if(!output)output=HDDefaultOutputPath(target.lastPathComponent.stringByDeletingPathExtension,mode);
    if(!output.isAbsolutePath)output=[NSFileManager.defaultManager.currentDirectoryPath stringByAppendingPathComponent:output];
    output=HDRealPath(HDHostPath(output.stringByStandardizingPath));
    if(![HDProtocolText(output) isEqualToString:output])return HDFail(HDError(64,@"Output path contains protocol control characters or exceeds 4096 characters."));
    const char *workerFD=getenv("HDUMP_WORKER_FD"),*seed=getenv("HDUMP_WORKER_SEED");
    NSUUID *workerSeed=workerFD && seed && strnlen(seed,37)==36?[[NSUUID alloc] initWithUUIDString:@(seed)]:nil;
    hdJobSeed=workerSeed?workerSeed.UUIDString:NSUUID.UUID.UUIDString;
    NSMutableArray *requests=[NSMutableArray array];NSArray *jobs=HDJobs(images,output,requests);
    if(![mode isEqualToString:@"runtime"])jobs=@[];
    if(jobs.count && jobs.count>4096)return HDFail(HDError(65,@"Too many injection jobs."));
    if(jobs.count && geteuid()!=0)return HDFail(HDError(77,@"Runtime app exports need the installed setuid hdump (postinst chmod 4755)."));
    NSString *runtime=HDJBPath("/usr/lib/hdump/libhdumpruntime.dylib");
    if(jobs.count && (!runtime || access(runtime.fileSystemRepresentation,R_OK)!=0))return HDFail(HDError(69,@"libhdumpruntime.dylib is missing."));
    if(jobs.count)for(HDumpImage *image in images)if(!image.hostExecutable)return HDFail(HDError(65,@"Cannot mix injected app images with local images in one export."));
    NSString *cachePath=cache&&[mode isEqualToString:@"ipsw"]?HDSharedCachePath():nil;
    if(cache&&[mode isEqualToString:@"ipsw"]&&!cachePath)return HDFail(HDError(66,@"No readable regular dyld_shared_cache_arm64e file was found in the system or Cryptex locations."));
    // Worker side: re-executed hdump (never a bare fork(): libobjc aborts a forked child that hits +initialize).
    // The supervisor passes the resolved output path in argv, so both processes compute the same plan.
    if(workerFD){
        BOOL valid=strcmp(workerFD,"3")==0 && workerSeed!=nil;unsetenv("HDUMP_WORKER_FD");unsetenv("HDUMP_WORKER_SEED");
        int kind=0;socklen_t length=sizeof(kind);struct sockaddr_storage peer;socklen_t peerLength=sizeof(peer);
        if(!valid || getsockopt(3,SOL_SOCKET,SO_TYPE,&kind,&length)!=0 || kind!=SOCK_STREAM || getpeername(3,(struct sockaddr *)&peer,&peerLength)!=0 || peer.ss_family!=AF_UNIX)
            return HDFail(HDError(64,@"Invalid worker channel or session seed."));
        if(fcntl(3,F_SETFD,FD_CLOEXEC)<0)return HDFail(HDError(71,@"Cannot secure the worker channel."));
        int code=0;@try{code=HDDumpWorker(mode,target,output,requests,jobs,cachePath,searchPath,zip,decrypt,3);}@catch(NSException *exception){code=HDFail(HDError(70,exception.reason));}
        close(3);fflush(NULL);return code;
    }
    if([mode isEqualToString:@"ipsw"] && !cache && !HDPrepareStaticRequests(requests,output,YES,decrypt,&error))return HDFail(error);
    if(HDInterrupted())return HDFail(HDError(HDInterruptionStatus(),@"Export interrupted."));
    char self[4096];uint32_t selfSize=sizeof(self);if(_NSGetExecutablePath(self,&selfSize)!=0)return HDFail(HDError(71,@"Cannot resolve hdump executable path."));
    char *selfReal=realpath(self,NULL);NSString *selfPath=selfReal?@(selfReal):@(self);free(selfReal);
    int channel[2];if(socketpair(AF_UNIX,SOCK_STREAM,0,channel)!=0)return HDFail(HDError(71,@(strerror(errno))));
    // Keep the source socket above fd 3; a dup2(source, 3) must always clear CLOEXEC.
    for(int i=0;i<2;i++){
        int high=fcntl(channel[i],F_DUPFD_CLOEXEC,4);
        if(high<0){int saved=errno;close(channel[0]);close(channel[1]);return HDFail(HDError(71,@(strerror(saved))));}
        close(channel[i]);channel[i]=high;
    }
    NSMutableArray<NSString *> *workerArgs=[NSMutableArray arrayWithObjects:selfPath,@"dump",@"--mode",mode,@"-o",output,@"--launcher",launcher,nil];
    if(filter)[workerArgs addObjectsFromArray:@[@"--image",filter]];if(zip)[workerArgs addObject:@"--zip"];if(decrypt)[workerArgs addObject:@"--decrypt"];[workerArgs addObjectsFromArray:@[@"--",target]];
    size_t argCount=workerArgs.count;char **workerArgv=calloc(argCount+1,sizeof(char *));
    size_t envCount=0;while(environ[envCount])envCount++;char **workerEnv=calloc(envCount+3,sizeof(char *));size_t envOut=0;
    BOOL allocated=workerArgv && workerEnv;
    if(allocated)for(size_t i=0;i<argCount;i++){workerArgv[i]=strdup(workerArgs[i].fileSystemRepresentation);if(!workerArgv[i])allocated=NO;}
    if(!allocated){
        if(workerArgv)for(size_t i=0;i<argCount;i++)free(workerArgv[i]);free(workerArgv);free(workerEnv);
        close(channel[0]);close(channel[1]);return HDFail(HDError(71,@"Cannot allocate worker arguments."));
    }
    for(size_t i=0;i<envCount;i++)if(strncmp(environ[i],"HDUMP_WORKER_FD=",16)!=0&&strncmp(environ[i],"HDUMP_WORKER_SEED=",18)!=0)workerEnv[envOut++]=environ[i];
    workerEnv[envOut++]="HDUMP_WORKER_FD=3";char seedEnv[64];snprintf(seedEnv,sizeof seedEnv,"HDUMP_WORKER_SEED=%s",hdJobSeed.UTF8String);workerEnv[envOut++]=seedEnv;workerEnv[envOut]=NULL;
    posix_spawn_file_actions_t actions;posix_spawnattr_t attributes;
    int spawnError=posix_spawn_file_actions_init(&actions);BOOL actionsReady=spawnError==0,attributesReady=NO;
    if(!spawnError){spawnError=posix_spawnattr_init(&attributes);attributesReady=spawnError==0;}
    if(!spawnError)spawnError=posix_spawnattr_setflags(&attributes,POSIX_SPAWN_SETPGROUP|POSIX_SPAWN_SETSIGDEF|POSIX_SPAWN_SETSIGMASK);
    if(!spawnError)spawnError=posix_spawnattr_setpgroup(&attributes,0);
    sigset_t empty,defaults;sigemptyset(&empty);sigemptyset(&defaults);sigaddset(&defaults,SIGINT);sigaddset(&defaults,SIGTERM);sigaddset(&defaults,SIGPIPE);
    if(!spawnError)spawnError=posix_spawnattr_setsigmask(&attributes,&empty);
    if(!spawnError)spawnError=posix_spawnattr_setsigdefault(&attributes,&defaults);
    if(!spawnError)spawnError=posix_spawn_file_actions_adddup2(&actions,channel[1],3);
    fflush(NULL);pid_t worker=0;
    if(!spawnError)spawnError=posix_spawn(&worker,self,&actions,&attributes,workerArgv,workerEnv);
    if(actionsReady)posix_spawn_file_actions_destroy(&actions);if(attributesReady)posix_spawnattr_destroy(&attributes);
    for(size_t i=0;i<argCount;i++)free(workerArgv[i]);free(workerArgv);free(workerEnv);
    if(spawnError!=0){
        close(channel[0]);close(channel[1]);
        // RootHide can return 202 after creating and killing this child.
        if(spawnError==202 && worker>0)while(waitpid(worker,NULL,0)<0 && errno==EINTR){}
        return HDFail(HDError(71,spawnError==202?@"RootHide refused the output worker after jbdSpawnPatchChild failed (rc=202).":@(strerror(spawnError))));
    }
    NSTimeInterval workerTimeout=[mode isEqualToString:@"runtime"] && !jobs.count?30:0;
    close(channel[1]);return HDSupervise(worker,channel[0],jobs,runtime?HDRealPath(runtime):@"",launcher,workerTimeout);
}
int main(int argc,const char *argv[]) {
    @autoreleasepool {@try{return HDMain(argc,argv);}@catch(NSException *exception){return HDFail(HDError(70,exception.reason));}}
}
