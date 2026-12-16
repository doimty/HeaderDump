#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#import "HDumpProcess.h"
#import "HDumpFiles.h"
#import "HDumpLaunch.h"
#include <fcntl.h>
#include <grp.h>
#include <poll.h>
#include <signal.h>
#include <spawn.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
#import <dispatch/dispatch.h>

extern int posix_spawnattr_set_persona_np(const posix_spawnattr_t *,uid_t,uint32_t) __attribute__((weak_import));
extern int posix_spawnattr_set_persona_uid_np(const posix_spawnattr_t *,uid_t) __attribute__((weak_import));
extern int posix_spawnattr_set_persona_gid_np(const posix_spawnattr_t *,gid_t) __attribute__((weak_import));
static volatile sig_atomic_t hdSignal;
static void HDSignal(int sig){hdSignal=sig;}
void HDInstallSignalHandlers(void){struct sigaction a={0};a.sa_handler=HDSignal;sigemptyset(&a.sa_mask);sigaction(SIGINT,&a,NULL);sigaction(SIGTERM,&a,NULL);signal(SIGPIPE,SIG_IGN);}
BOOL HDInterrupted(void){return hdSignal!=0;}
BOOL HDMonitorCancellation(NSError **error){
    const char *enabled=getenv("HDUMP_CANCEL_STDIN");
    if(!enabled || strcmp(enabled,"1")!=0)return YES;
    unsetenv("HDUMP_CANCEL_STDIN");
    struct stat st;
    if(fstat(STDIN_FILENO,&st)!=0 || !S_ISSOCK(st.st_mode)){
        if(error)*error=HDError(64,@"The UI cancellation channel must be a socket.");return NO;
    }
    int fd=fcntl(STDIN_FILENO,F_DUPFD_CLOEXEC,3);
    if(fd<0){if(error)*error=HDError(71,@(strerror(errno)));return NO;}
    static dispatch_source_t cancellation;
    cancellation=dispatch_source_create(DISPATCH_SOURCE_TYPE_READ,(uintptr_t)fd,0,dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0));
    if(!cancellation){close(fd);if(error)*error=HDError(71,@"Cannot monitor the UI cancellation channel.");return NO;}
    dispatch_source_set_event_handler(cancellation,^{
        char byte;ssize_t count=recv(fd,&byte,1,MSG_DONTWAIT);
        if(count>=0){hdSignal=SIGTERM;dispatch_source_cancel(cancellation);}
    });
    dispatch_source_set_cancel_handler(cancellation,^{close(fd);});
    dispatch_resume(cancellation);return YES;
}
static double HDClock(void){struct timespec t;clock_gettime(CLOCK_MONOTONIC,&t);return (double)t.tv_sec+(double)t.tv_nsec/1e9;}
static BOOL HDTransfer(int fd,void *buffer,size_t size,BOOL writing){
    char *p=buffer;while(size){ssize_t n=writing?write(fd,p,size):read(fd,p,size);if(n<0&&errno==EINTR&&!hdSignal)continue;if(n<=0)return NO;p+=n;size-=(size_t)n;}return YES;
}
static void HDKill(pid_t pid){kill(-pid,SIGKILL);kill(pid,SIGKILL);}
static int HDWait(pid_t pid,NSTimeInterval timeout,NSError **error){
    double end=HDClock()+timeout;int status=0;
    for(;;){
        pid_t rc=waitpid(pid,&status,WNOHANG);
        if(rc==pid)break;
        if(rc<0&&errno!=EINTR){if(error)*error=HDError(71,@(strerror(errno)));return 71;}
        if(hdSignal || HDClock()>=end){HDKill(pid);while(waitpid(pid,&status,0)<0&&errno==EINTR){}if(error)*error=HDError(hdSignal?128+hdSignal:124,hdSignal?@"Export interrupted.":@"Child timed out; its process group was killed.");return hdSignal?128+hdSignal:124;}
        struct timespec delay={.tv_sec=0,.tv_nsec=50000000};nanosleep(&delay,NULL);
    }
    if(WIFSIGNALED(status)){int code=128+WTERMSIG(status);if(error)*error=HDError(code,[NSString stringWithFormat:@"Child terminated by signal %d.",WTERMSIG(status)]);return code;}
    int code=WIFEXITED(status)?WEXITSTATUS(status):70;
    if(code&&error)*error=HDError(code,[NSString stringWithFormat:@"Child exited with status %d.",code]);return code;
}
static int HDSpawn(NSString *tool,NSArray<NSString *> *arguments,NSArray<NSString *> *environment,BOOL injected,pid_t *pid,NSError **error){
    char **argv=calloc(arguments.count+2,sizeof(char *)),**env=calloc(environment.count+1,sizeof(char *));
    if(!argv||!env){free(argv);free(env);if(error)*error=HDError(71,@"Out of memory.");return ENOMEM;}
    argv[0]=(char *)tool.fileSystemRepresentation;
    for(NSUInteger i=0;i<arguments.count;i++)argv[i+1]=(char *)arguments[i].UTF8String;
    for(NSUInteger i=0;i<environment.count;i++)env[i]=(char *)environment[i].UTF8String;
    int rc=0;
    // Persona spawn needs com.apple.private.persona-mgmt and a valid persona; when the kernel
    // refuses it (EPERM/EINVAL/ENOTSUP), retry once as root. The runtime dylib only reads ObjC metadata.
    for(int attempt=0;attempt<(injected?2:1);attempt++){
    BOOL usePersona=injected&&attempt==0;
    posix_spawnattr_t attr;posix_spawn_file_actions_t actions;
    rc=posix_spawnattr_init(&attr);if(rc)goto done;
    rc=posix_spawn_file_actions_init(&actions);if(rc){posix_spawnattr_destroy(&attr);goto done;}
    short flags=POSIX_SPAWN_SETPGROUP|POSIX_SPAWN_SETSIGDEF|POSIX_SPAWN_SETSIGMASK;
    flags|=POSIX_SPAWN_CLOEXEC_DEFAULT;
    if(injected)flags|=POSIX_SPAWN_START_SUSPENDED;
    rc=posix_spawnattr_setflags(&attr,flags);
    if(!rc)rc=posix_spawnattr_setpgroup(&attr,0);
    sigset_t empty,defaults;sigemptyset(&empty);sigemptyset(&defaults);sigaddset(&defaults,SIGINT);sigaddset(&defaults,SIGTERM);sigaddset(&defaults,SIGPIPE);
    if(!rc)rc=posix_spawnattr_setsigmask(&attr,&empty);
    if(!rc)rc=posix_spawnattr_setsigdefault(&attr,&defaults);
    if(usePersona && !rc){
        // Root caller triggers the jailbreak spawn hook. Kernel persona sets mobile credentials
        // before any dyld initializer, including constructors from the target's own dependencies.
        if(!posix_spawnattr_set_persona_np||!posix_spawnattr_set_persona_uid_np||!posix_spawnattr_set_persona_gid_np)rc=ENOTSUP;
        else {
            rc=posix_spawnattr_set_persona_np(&attr,99,1); // POSIX_SPAWN_PERSONA_FLAGS_OVERRIDE
            if(!rc)rc=posix_spawnattr_set_persona_uid_np(&attr,HD_MOBILE_UID);
            if(!rc)rc=posix_spawnattr_set_persona_gid_np(&attr,HD_MOBILE_GID);
        }
    }
    if(!rc)rc=posix_spawn_file_actions_addopen(&actions,STDIN_FILENO,"/dev/null",O_RDONLY,0);
    // Children cannot forge hdump's PROGRESS / OK / ERR protocol.
    if(!rc)rc=posix_spawn_file_actions_addopen(&actions,STDOUT_FILENO,"/dev/null",O_WRONLY,0);
    if(!rc)rc=posix_spawn_file_actions_addopen(&actions,STDERR_FILENO,"/dev/null",O_WRONLY,0);
    if(!rc)rc=posix_spawn(pid,tool.fileSystemRepresentation,&actions,&attr,argv,env);
    posix_spawn_file_actions_destroy(&actions);posix_spawnattr_destroy(&attr);
    if(rc==202&&*pid>0){int status;while(waitpid(*pid,&status,0)<0&&errno==EINTR){}*pid=0;} // RootHide hook killed the child after jbdSpawnPatchChild failed
    if(usePersona&&rc){fprintf(stderr,"hdump: persona spawn failed (rc=%d), retrying as root without persona\n",rc);continue;}
    break;
    }
    if(!rc&&injected&&kill(*pid,SIGCONT)!=0){rc=errno;HDKill(*pid);int status;while(waitpid(*pid,&status,0)<0&&errno==EINTR){}}
done:
    free(argv);free(env);if(rc&&error)*error=HDError(71,[NSString stringWithFormat:@"Cannot spawn %@: rc=%d (%@)",tool,rc,rc==202?@"RootHide jbdSpawnPatchChild failed; check jailbreakd log":@(strerror(rc))]);return rc;
}
int HDRunTool(NSString *tool,NSArray<NSString *> *arguments,NSArray<NSString *> *environment,NSTimeInterval timeout,NSError **error){
    pid_t pid=0;if(HDSpawn(tool,arguments,environment,NO,&pid,error))return 71;return HDWait(pid,timeout,error);
}
static BOOL HDOwnCopiedTree(NSString *path,NSError **error){
    struct stat st;
    if(lstat(path.fileSystemRepresentation,&st)!=0 || lchown(path.fileSystemRepresentation,HD_MOBILE_UID,HD_MOBILE_GID)!=0){if(error)*error=HDError(74,@(strerror(errno)));return NO;}
    if(S_ISDIR(st.st_mode)){
        NSArray *children=[NSFileManager.defaultManager contentsOfDirectoryAtPath:path error:error];if(!children)return NO;
        for(NSString *leaf in children)if(!HDOwnCopiedTree([path stringByAppendingPathComponent:leaf],error))return NO;
    }
    return YES;
}
static BOOL HDCopyContainerOutput(NSString *base,NSString *session,NSError **error){
    NSFileManager *fm=NSFileManager.defaultManager;
    if(!base || ![fm fileExistsAtPath:base])return YES; // The worker diagnoses an absent completion marker.
    NSArray *children=[fm contentsOfDirectoryAtPath:base error:error];if(!children)return NO;
    for(NSString *leaf in children){
        NSString *source=[base stringByAppendingPathComponent:leaf];
        if([leaf isEqualToString:@"session"]){
            NSArray *files=[fm contentsOfDirectoryAtPath:source error:error];if(!files)return NO;
            for(NSString *file in files){
                NSString *dest=[session stringByAppendingPathComponent:file];[fm removeItemAtPath:dest error:nil];
                if(![fm copyItemAtPath:[source stringByAppendingPathComponent:file] toPath:dest error:error] || !HDOwnCopiedTree(dest,error))return NO;
            }
        }else{
            NSString *dest=[session.stringByDeletingLastPathComponent stringByAppendingPathComponent:leaf];[fm removeItemAtPath:dest error:nil];
            if(![fm copyItemAtPath:source toPath:dest error:error] || !HDOwnCopiedTree(dest,error))return NO;
        }
    }
    return [fm removeItemAtPath:base error:error];
}
// The supervisor sees the real root filesystem; tweak and request paths live under jbroot.
static NSString *HDRequestsDirectoryPath(void){return HDJBPath("/var/mobile/Library/Caches/HeaderDump/requests");}
static NSString *HDTweaksDirectoryPath(void){
    // Dopamine/ElleKit read jbroot/usr/lib/TweakInject; MobileSubstrate/DynamicLibraries links there.
    for(NSString *candidate in @[HDJBPath("/usr/lib/TweakInject")?:@"",HDJBPath("/Library/MobileSubstrate/DynamicLibraries")?:@""]){
        BOOL dir=NO;if(candidate.length && [NSFileManager.defaultManager fileExistsAtPath:candidate isDirectory:&dir] && dir)return candidate;
    }
    return HDJBPath("/usr/lib/TweakInject");
}
#define HDRequestsDirectory HDRequestsDirectoryPath()
#define HDTweaksDirectory HDTweaksDirectoryPath()
static NSString *const HDTweakName=@"zzzHeaderDumpRuntime";
static BOOL HDCleanupFrontBoardJob(NSError **error){
    NSFileManager *fm=NSFileManager.defaultManager;NSError *failure=nil;
    for(NSString *directory in @[HDRequestsDirectory,HDTweaksDirectory]){
        struct stat st;
        if(lstat(directory.fileSystemRepresentation,&st)!=0){if(errno!=ENOENT && !failure)failure=HDError(74,@(strerror(errno)));continue;}
        NSError *readError=nil;NSArray *leaves=[fm contentsOfDirectoryAtPath:directory error:&readError];
        if(!leaves){if(!failure)failure=readError;continue;}
        for(NSString *leaf in leaves){
            if([directory isEqualToString:HDTweaksDirectory] && ![leaf hasPrefix:[HDTweakName stringByAppendingString:@"."]])continue;
            NSError *removeError=nil;
            if(![fm removeItemAtPath:[directory stringByAppendingPathComponent:leaf] error:&removeError] && !failure)failure=removeError;
        }
    }
    if(failure && error)*error=failure;return failure==nil;
}
static BOOL HDFBSAttributes(NSString *path,mode_t mode,uid_t uid,gid_t gid,NSError **error){
    if(chown(path.fileSystemRepresentation,uid,gid)==0 && chmod(path.fileSystemRepresentation,mode)==0)return YES;
    if(error)*error=HDError(74,@(strerror(errno)));return NO;
}
static BOOL HDPrepareFrontBoardJob(NSString *bundleID,NSDictionary *job,NSString *runtime,NSString *json,NSError **error){
    NSFileManager *fm=NSFileManager.defaultManager;
    if(!bundleID.length || ![bundleID.lastPathComponent isEqualToString:bundleID]){if(error)*error=HDError(65,@"Invalid FrontBoard bundle identifier.");return NO;}
    id images=[NSJSONSerialization JSONObjectWithData:[json dataUsingEncoding:NSUTF8StringEncoding] options:0 error:error];
    if(![images isKindOfClass:NSArray.class]){if(error && !*error)*error=HDError(65,@"Invalid FrontBoard image requests.");return NO;}
    if(![fm createDirectoryAtPath:HDRequestsDirectory withIntermediateDirectories:YES attributes:@{NSFilePosixPermissions:@0755} error:error] || !HDFBSAttributes(HDRequestsDirectory,0755,HD_MOBILE_UID,HD_MOBILE_GID,error))return NO;
    NSString *request=[HDRequestsDirectory stringByAppendingPathComponent:[bundleID stringByAppendingString:@".json"]];
    if(!HDWriteJSON(@{@"token":job[@"token"],@"session":job[@"session"],@"images":images,@"created":@((long long)time(NULL))},request,error) || !HDFBSAttributes(request,0644,HD_MOBILE_UID,HD_MOBILE_GID,error))return NO;
    BOOL tweakDir=NO;if(![fm fileExistsAtPath:HDTweaksDirectory isDirectory:&tweakDir] || !tweakDir){if(error)*error=HDError(69,[@"Tweak loader directory not found: " stringByAppendingString:HDTweaksDirectory?:@"(jbroot unavailable)"]);return NO;}
    NSString *dylib=[HDTweaksDirectory stringByAppendingPathComponent:[HDTweakName stringByAppendingString:@".dylib"]];
    NSString *filter=[HDTweaksDirectory stringByAppendingPathComponent:[HDTweakName stringByAppendingString:@".plist"]];
    // Copy bytes so even a source symlink produces a regular, independently removable dylib.
    NSData *library=[NSData dataWithContentsOfFile:HDHostPath(runtime) options:0 error:error];
    if(!library || ![library writeToFile:dylib options:NSDataWritingAtomic error:error] || !HDFBSAttributes(dylib,0644,0,0,error))return NO;
    NSData *plist=[NSPropertyListSerialization dataWithPropertyList:@{@"Filter":@{@"Bundles":@[bundleID]}} format:NSPropertyListXMLFormat_v1_0 options:0 error:error];
    return plist && [plist writeToFile:filter options:NSDataWritingAtomic error:error] && HDFBSAttributes(filter,0644,0,0,error);
}
static BOOL HDRunFrontBoardJob(NSString *bundleID,NSDictionary *job,NSString *runtime,NSString *json,NSError **error){
    pid_t pid=0;BOOL ok=NO;
    @try{
        if(!HDCleanupFrontBoardJob(error))return NO;
        if(hdSignal){if(error)*error=HDError(128+hdSignal,@"Export interrupted.");return NO;}
        if(!HDPrepareFrontBoardJob(bundleID,job,runtime,json,error))return NO;
        if(hdSignal){if(error)*error=HDError(128+hdSignal,@"Export interrupted.");return NO;}
        if(!HDLaunchAppViaFBS(bundleID,@{},&pid,error))return NO;
        NSString *container=nil,*base=nil;double end=HDClock()+30,exitedAt=0;BOOL finished=NO;
        for(;;){
            if(hdSignal)break;
            if(!container)container=HDAppDataContainer(bundleID);
            if(container){
                base=HDHostPath([container stringByAppendingPathComponent:[NSString stringWithFormat:@"tmp/hdump-%@",job[@"token"]]]);
                if([NSFileManager.defaultManager fileExistsAtPath:[base stringByAppendingPathComponent:@"session/done.json"]]){finished=YES;break;}
            }
            double now=HDClock();
            if(pid>0 && !exitedAt && kill(pid,0)<0 && errno==ESRCH)exitedAt=now;
            if(exitedAt && now-exitedAt>=1){finished=YES;break;}
            if(now>=end)break;
            struct timespec delay={.tv_sec=0,.tv_nsec=50000000};nanosleep(&delay,NULL);
        }
        if(pid>0){kill(pid,SIGKILL);pid=0;}
        if(hdSignal || !finished){if(error)*error=HDError(hdSignal?128+hdSignal:124,hdSignal?@"Export interrupted.":@"FrontBoard-launched app did not finish");return NO;}
        ok=HDCopyContainerOutput(base,HDHostPath(job[@"session"]),error);
    }@finally{
        if(pid>0)kill(pid,SIGKILL);
        NSError *cleanupError=nil;
        if(!HDCleanupFrontBoardJob(&cleanupError)){if(error && !*error)*error=cleanupError;ok=NO;}
    }
    return ok;
}
typedef struct {int32_t code;char message[1024];} HDReply;
BOOL HDRequestInjectedJob(int channel,NSUInteger index,NSDictionary *job,NSError **error){
    uint32_t request=(uint32_t)index;HDReply reply={0};
    if(!HDTransfer(channel,&request,sizeof request,YES)){if(error)*error=HDError(71,@"Root supervisor disconnected.");return NO;}
    // FrontBoard may spend 25 s launching before the runtime's 30 s completion window.
    NSUInteger previous=NSUIntegerMax;double deadline=HDClock()+65;
    for(;;){
        struct pollfd p={.fd=channel,.events=POLLIN};int ready=poll(&p,1,100);
        if(ready<0 && errno==EINTR && !hdSignal)continue;
        if(hdSignal || HDClock()>=deadline || ready<0){if(error)*error=HDError(hdSignal?128+hdSignal:124,@"Injection response interrupted or timed out.");return NO;}
        // Only the mobile worker reads files controlled by the injected process.
        id progress=HDReadJSON([HDHostPath(job[@"session"]) stringByAppendingPathComponent:@"progress.json"]);
        if([progress isKindOfClass:NSDictionary.class] && [progress[@"done"] isKindOfClass:NSNumber.class] && [progress[@"total"] isKindOfClass:NSNumber.class] && [progress[@"item"] isKindOfClass:NSString.class]){
            NSUInteger done=[progress[@"done"] unsignedIntegerValue],total=[job[@"requests"] count];
            if(done<=total && [progress[@"total"] unsignedIntegerValue]==total && done!=previous){
                previous=done;HDSetProgress([job[@"base"] unsignedIntegerValue]+done,[job[@"total"] unsignedIntegerValue],progress[@"item"]);
            }
        }
        if(p.revents&POLLIN)break;
        if(p.revents&(POLLHUP|POLLERR|POLLNVAL)){if(error)*error=HDError(71,@"Root supervisor disconnected.");return NO;}
    }
    if(!HDTransfer(channel,&reply,sizeof reply,NO)){if(error)*error=HDError(71,@"Root supervisor disconnected.");return NO;}
    reply.message[sizeof reply.message-1]=0;
    if(reply.code){if(error)*error=HDError(reply.code,@(reply.message));return NO;}return YES;
}
int HDSupervise(pid_t worker,int channel,NSArray<NSDictionary *> *jobs,NSString *runtime,NSString *launcher){
    NSUInteger nextJob=0;int status=0;double interruptedAt=0;
    if(geteuid()==0){
        gid_t group=HD_MOBILE_GID;
        if(setgroups(1,&group)!=0){
            kill(worker,SIGKILL);while(waitpid(worker,&status,0)<0 && errno==EINTR){}
            close(channel);fprintf(stderr,"ERR Cannot restrict supervisor supplementary groups.\n");return 77;
        }
    }
    for(;;){
        if(hdSignal){if(!interruptedAt)interruptedAt=HDClock();kill(worker,HDClock()-interruptedAt>1?SIGKILL:SIGTERM);}
        pid_t done=waitpid(worker,&status,WNOHANG);if(done==worker)break;if(done<0&&errno!=EINTR){close(channel);fprintf(stderr,"ERR Cannot wait for output worker.\n");return 71;}
        struct pollfd p={.fd=channel,.events=POLLIN};int ready=poll(&p,1,100);
        if(ready<0&&errno==EINTR)continue;
        if(ready<0){kill(worker,SIGTERM);continue;}
        if(!(p.revents&POLLIN))continue;
        uint32_t index=0;
        if(!HDTransfer(channel,&index,sizeof index,NO)){while(waitpid(worker,&status,0)<0&&errno==EINTR){}break;}
        NSError *error=nil;HDReply reply={0};
        if(index!=nextJob || index>=jobs.count)error=HDError(77,@"Invalid injection job index.");
        else {
            nextJob++;NSDictionary *job=jobs[index];
            NSData *data=[NSJSONSerialization dataWithJSONObject:job[@"requests"] options:0 error:&error];
            NSString *json=data?[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding]:nil;
            if(data.length>128*1024)error=HDError(65,@"Image request exceeds environment limit.");
            if(!error){
                NSArray *env=@[@"PATH=/usr/bin:/bin:/usr/sbin:/sbin",@"HOME=/var/mobile",@"USER=mobile",@"LOGNAME=mobile",@"TMPDIR=/var/mobile/Library/Caches",[NSString stringWithFormat:@"DYLD_INSERT_LIBRARIES=%@",runtime],[NSString stringWithFormat:@"HDUMP_OUT=%@",job[@"session"]],[NSString stringWithFormat:@"HDUMP_IMAGES=%@",json],[NSString stringWithFormat:@"HDUMP_TOKEN=%@",job[@"token"]]];
                pid_t pid=0;BOOL frontboard=[launcher isEqualToString:@"fbs"];
                if(!frontboard && !HDSpawn(HDHostPath(job[@"executable"]),@[],env,YES,&pid,&error))HDWait(pid,30,&error);
                else if(![launcher isEqualToString:@"spawn"]){
                    NSString *bundleID=HDAppBundleIDForExecutable(job[@"executable"]);
                    if(bundleID){
                        if(!frontboard)fprintf(stderr,"hdump: falling back to FrontBoard launch\n");error=nil;
                        HDRunFrontBoardJob(bundleID,job,runtime,json,&error);
                    }else if(frontboard)error=HDError(69,@"FrontBoard launch requires an application executable.");
                }
            }
        }
        if(error){reply.code=(int32_t)error.code;strlcpy(reply.message,error.localizedDescription.UTF8String,sizeof reply.message);}
        if(!HDTransfer(channel,&reply,sizeof reply,YES)){kill(worker,SIGTERM);}
    }
    close(channel);
    if(WIFSIGNALED(status))fprintf(stderr,"ERR Output worker terminated by signal %d.\n",WTERMSIG(status));
    return WIFEXITED(status)?WEXITSTATUS(status):(WIFSIGNALED(status)?128+WTERMSIG(status):70);
}
