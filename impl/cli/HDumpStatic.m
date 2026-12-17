#import "HDumpStatic.h"
#import "HDumpFiles.h"
#import "HDumpModel.h"
#import "HDumpProcess.h"
#import "HDumpDecrypt.h"
#include <errno.h>
#include <fcntl.h>
#include <grp.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static BOOL HDStaticHeadersExist(NSString *output,NSError **error) {
    struct stat root;
    if(lstat(output.fileSystemRepresentation,&root)!=0 || !S_ISDIR(root.st_mode) || root.st_uid!=HD_MOBILE_UID || root.st_gid!=HD_MOBILE_GID){
        if(error)*error=HDError(74,@"ipsw output must be a mobile:mobile directory without a final symlink.");return NO;
    }
    __block NSError *enumerationError=nil;BOOL found=NO;
    NSDirectoryEnumerator<NSURL *> *walk=[NSFileManager.defaultManager enumeratorAtURL:[NSURL fileURLWithPath:output isDirectory:YES] includingPropertiesForKeys:nil options:0 errorHandler:^BOOL(NSURL *url,NSError *failure){
        enumerationError=HDError(74,[NSString stringWithFormat:@"Cannot inspect ipsw output %@: %@",url.lastPathComponent,failure.localizedDescription]);return NO;
    }];
    if(!walk){if(error)*error=HDError(74,@"Cannot enumerate ipsw output.");return NO;}
    for(NSURL *entry in walk){
        if(HDInterrupted()){if(error)*error=HDError(HDInterruptionStatus(),@"Export interrupted while inspecting ipsw output.");return NO;}
        struct stat st;
        if(lstat(entry.path.fileSystemRepresentation,&st)!=0 || (!S_ISDIR(st.st_mode) && !S_ISREG(st.st_mode)) || st.st_uid!=HD_MOBILE_UID || st.st_gid!=HD_MOBILE_GID){
            if(error)*error=HDError(74,@"ipsw output contains an inaccessible, linked, special, or incorrectly owned entry.");return NO;
        }
        // ipsw nests headers under the image name, which may itself end in .h.
        // Directories remain traversable; only regular .h files count as output.
        if(S_ISDIR(st.st_mode) || ![entry.pathExtension.lowercaseString isEqualToString:@"h"])continue;
        int fd=open(entry.path.fileSystemRepresentation,O_RDONLY|O_NOFOLLOW|O_CLOEXEC|O_NONBLOCK);
        struct stat opened;
        BOOL valid=fd>=0 && fstat(fd,&opened)==0 && S_ISREG(opened.st_mode) && opened.st_dev==st.st_dev && opened.st_ino==st.st_ino && opened.st_uid==HD_MOBILE_UID && opened.st_gid==HD_MOBILE_GID && opened.st_size>0;
        if(fd>=0)close(fd);
        if(!valid){if(error)*error=HDError(74,@"ipsw generated an empty, changed, or unreadable header.");return NO;}
        found=YES;
    }
    if(enumerationError){if(error)*error=enumerationError;return NO;}
    if(!found){if(error)*error=HDError(65,@"ipsw found no Objective-C classes to dump. Umbrella frameworks such as UIKit hold none (try UIKitCore).");return NO;}
    return YES;
}

static BOOL HDExecutableFile(NSString *path) {
    struct stat st;
    // X_OK is also true for a searchable directory. Allow PATH symlinks to
    // executables, but skip directories/special files so later entries can win.
    return stat(path.fileSystemRepresentation,&st)==0 && S_ISREG(st.st_mode) && access(path.fileSystemRepresentation,X_OK)==0;
}
NSString *HDLocateIPSW(NSString *searchPath) {
    NSString *bundled=HDJBPath("/usr/libexec/hdump/ipsw");
    if(bundled && HDExecutableFile(bundled))return bundled;
    for(NSString *entry in [searchPath componentsSeparatedByString:@":"]){
        // Resolve PATH only in the permanently unprivileged worker; ignore relative components.
        if(!entry.isAbsolutePath)continue;NSString *path=[entry stringByAppendingPathComponent:@"ipsw"];
        if(HDExecutableFile(path))return path;
        path=HDHostPath(path);if(HDExecutableFile(path))return path;
    }return nil;
}
BOOL HDPrepareStaticRequests(NSMutableArray<NSDictionary *> *requests,NSString *output,BOOL supervisor,BOOL decrypt,NSError **error) {
    if(HDInterrupted()){if(error)*error=HDError(HDInterruptionStatus(),@"Export interrupted before static preparation.");return NO;}
    // Refuse encrypted input before creating output or entering any FairPlay path.
    if(!decrypt)for(NSDictionary *request in requests){
        if(HDInterrupted()){if(error)*error=HDError(HDInterruptionStatus(),@"Export interrupted during static preflight.");return NO;}
        NSString *path=request[@"path"];uint32_t crypt=0;
        if(!HDInspectMachO(path,NULL,&crypt,error))return NO;
        if(crypt){if(error)*error=HDError(65,[NSString stringWithFormat:@"%@ is encrypted. Re-run with --decrypt (experimental) or use --mode runtime.",path.lastPathComponent]);return NO;}
    }
    NSString *view=HDHostPath(output),*directory=[view stringByAppendingPathComponent:@".hdump-decrypted"];
    NSFileManager *fm=NSFileManager.defaultManager;
    if(supervisor){
        // Output creation uses mobile credentials even though FairPlay needs root afterwards.
        uid_t uid=geteuid();gid_t gid=getegid(),mobile=HD_MOBILE_GID;BOOL ready=NO;
        if(uid==0 && (setgroups(1,&mobile)!=0 || setegid(mobile)!=0 || seteuid(HD_MOBILE_UID)!=0)){
            int saved=errno;seteuid(uid);setegid(gid);if(error)*error=HDError(77,[NSString stringWithFormat:@"Cannot prepare mobile output: %s",strerror(saved)]);return NO;
        }
        @try{
            if(HDPrepareOutputDirectory(view,error)){
                NSError *failure=nil;
                ready=[fm createDirectoryAtPath:directory withIntermediateDirectories:NO attributes:@{NSFilePosixPermissions:@0755} error:&failure];
                if(!ready && error)*error=HDError(73,[NSString stringWithFormat:@"Cannot create static working directory %@: %@",directory,failure.localizedDescription?:@"Creation failed."]);
            }
        }@finally{
            if(uid==0 && (seteuid(uid)!=0 || setegid(gid)!=0)){ready=NO;if(error)*error=HDError(77,@"Cannot restore root supervisor credentials for FairPlay decryption.");}
        }
        if(!ready)return NO;
    }
    for(NSString *path in @[view,directory]){
        struct stat st;
        if(lstat(path.fileSystemRepresentation,&st)!=0 || !S_ISDIR(st.st_mode) || st.st_uid!=HD_MOBILE_UID || st.st_gid!=HD_MOBILE_GID){if(error)*error=HDError(73,@"Static output must be a mobile:mobile directory without a final symlink.");return NO;}
    }
    // Before the worker runs, only the supervisor's scratch directory may be present.
    NSError *failure=nil;NSArray *entries=[fm contentsOfDirectoryAtPath:view error:&failure];
    if(!entries){if(error)*error=HDError(74,[NSString stringWithFormat:@"Cannot read static output directory %@: %@",view,failure.localizedDescription?:@"Read failed."]);return NO;}
    if(entries.count!=1 || ![entries[0] isEqualToString:@".hdump-decrypted"]){if(error)*error=HDError(73,@"Static output changed before the worker started; choose a new -o directory.");return NO;}
    for(NSUInteger i=0;i<requests.count;i++){
        if(HDInterrupted()){if(error)*error=HDError(HDInterruptionStatus(),@"Export interrupted during static preparation.");return NO;}
        NSDictionary *request=requests[i];NSString *path=request[@"path"];uint32_t crypt=0;
        if(!HDInspectMachO(path,NULL,&crypt,error))return NO;if(!crypt)continue;
        if(!decrypt){if(error)*error=HDError(65,[NSString stringWithFormat:@"%@ is encrypted. Re-run with --decrypt (experimental) or use --mode runtime.",path.lastPathComponent]);return NO;}
        NSString *copy=[directory stringByAppendingPathComponent:[request[@"output"] lastPathComponent]];
        if(supervisor && !HDDecryptMachO(path,copy,error))return NO;
        struct stat st;
        if(lstat(copy.fileSystemRepresentation,&st)!=0 || !S_ISREG(st.st_mode) || st.st_uid!=HD_MOBILE_UID || st.st_gid!=HD_MOBILE_GID || (st.st_mode&0777)!=0644){if(error)*error=HDError(65,[NSString stringWithFormat:@"FairPlay decryption failed for %@: the root supervisor did not provide a mobile-owned 0644 copy.",path]);return NO;}
        if(!HDInspectMachO(copy,NULL,&crypt,error))return NO;
        if(crypt){if(error)*error=HDError(65,[NSString stringWithFormat:@"FairPlay decryption failed for %@: the copy still has cryptid=%u.",path,crypt]);return NO;}
        NSMutableDictionary *prepared=[request mutableCopy];prepared[@"path"]=HDRealPath(copy);requests[i]=prepared;
    }
    return YES;
}
BOOL HDStaticDump(NSString *tool,NSArray<NSDictionary *> *requests,NSString *cache,NSError **error) {
    NSUInteger done=0;
    for(NSDictionary *request in requests){
        if(HDInterrupted()){if(error)*error=HDError(HDInterruptionStatus(),@"Export interrupted before static export.");return NO;}
        NSString *path=request[@"path"],*output=HDHostPath(request[@"output"]);
        HDSetProgress(done,requests.count,path.lastPathComponent);
        if(!cache){uint32_t crypt=0;if(!HDInspectMachO(path,NULL,&crypt,error))return NO;if(crypt){if(error)*error=HDError(65,[NSString stringWithFormat:@"FairPlay decryption failed for %@: encrypted input reached the worker (cryptid=%u).",path,crypt]);return NO;}}
        NSMutableArray *args=[NSMutableArray arrayWithObject:@"class-dump"];
        [args addObject:cache?HDHostPath(cache):HDHostPath(path)];
        // Pinned ipsw's File.Image accepts the install path. A basename can be
        // ambiguous and opens an interactive selector even though we resolved a path.
        if(cache)[args addObject:path];
        else{NSString *architecture=HDMachOArchitecture(path,error);if(!architecture)return NO;[args addObjectsFromArray:@[@"--arch",architecture]];}
        // The build script validates these flags against the pinned source before packaging.
        [args addObjectsFromArray:@[@"--headers",@"--output",output]];
        NSArray *env=@[@"PATH=/usr/bin:/bin",@"HOME=/var/mobile",@"USER=mobile",@"LOGNAME=mobile",@"TERM=dumb",@"NO_COLOR=1"];
        if(HDRunTool(tool,args,env,300,error)!=0)return NO;
        if(!HDStaticHeadersExist(output,error))return NO;
        HDSetProgress(++done,requests.count,path.lastPathComponent);
    }return YES;
}
