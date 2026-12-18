#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#import "HDumpProcess.h"
#import "HDumpFiles.h"
#import "HDumpLaunch.h"
#import <CoreFoundation/CoreFoundation.h>
#include <fcntl.h>
#include <dirent.h>
#include <grp.h>
#include <poll.h>
#include <signal.h>
#include <spawn.h>
#include <sys/socket.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
#import <dispatch/dispatch.h>
#include <CommonCrypto/CommonDigest.h>

extern int posix_spawnattr_set_persona_np(const posix_spawnattr_t *,uid_t,uint32_t) __attribute__((weak_import));
extern int posix_spawnattr_set_persona_uid_np(const posix_spawnattr_t *,uid_t) __attribute__((weak_import));
extern int posix_spawnattr_set_persona_gid_np(const posix_spawnattr_t *,gid_t) __attribute__((weak_import));
static volatile sig_atomic_t hdSignal;
static void HDSignal(int sig){hdSignal=sig;}
void HDInstallSignalHandlers(void){
    struct sigaction a={0};a.sa_handler=HDSignal;sigemptyset(&a.sa_mask);
    sigaction(SIGINT,&a,NULL);sigaction(SIGTERM,&a,NULL);signal(SIGPIPE,SIG_IGN);
    // SIG_IGN survives exec. Inheriting it for SIGCHLD can auto-reap workers
    // and helpers, making waitpid fail with ECHILD instead of their exit code.
    struct sigaction child={0};child.sa_handler=SIG_DFL;sigemptyset(&child.sa_mask);
    sigaction(SIGCHLD,&child,NULL);
    // A shell or spawning thread can block signals across exec. Our cleanup
    // handlers must receive these even when the caller's mask was inherited.
    sigset_t cancellation;sigemptyset(&cancellation);sigaddset(&cancellation,SIGINT);sigaddset(&cancellation,SIGTERM);
    sigprocmask(SIG_UNBLOCK,&cancellation,NULL);
}
BOOL HDInterrupted(void){return hdSignal!=0;}
int HDInterruptionStatus(void){sig_atomic_t sig=hdSignal;return sig?128+(int)sig:143;}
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
        char byte;ssize_t count;
        do{count=recv(fd,&byte,1,MSG_DONTWAIT);}while(count<0 && errno==EINTR);
        // A permanently failed socket cannot deliver the UI's stop request.
        // Treat it like EOF, while a readiness race may simply try again later.
        if(count>=0 || (errno!=EAGAIN && errno!=EWOULDBLOCK)){
            hdSignal=SIGTERM;dispatch_source_cancel(cancellation);
        }
    });
    dispatch_source_set_cancel_handler(cancellation,^{close(fd);});
    dispatch_resume(cancellation);return YES;
}
static double HDClock(void){struct timespec t;clock_gettime(CLOCK_MONOTONIC,&t);return (double)t.tv_sec+(double)t.tv_nsec/1e9;}
static BOOL HDTransfer(int fd,void *buffer,size_t size,BOOL writing){
    char *p=buffer;while(size){ssize_t n=writing?write(fd,p,size):read(fd,p,size);if(n<0&&errno==EINTR&&!hdSignal)continue;if(n<=0)return NO;p+=n;size-=(size_t)n;}return YES;
}
// poll readiness does not guarantee a complete stream message. Bound partial transfers
// too so a truncated reply or worker request cannot strand either process indefinitely.
static BOOL HDSocketTransfer(int fd,void *buffer,size_t size,BOOL writing,NSTimeInterval timeout){
    char *cursor=buffer;double deadline=HDClock()+timeout;
    while(size){
        if(hdSignal){errno=EINTR;return NO;}
        if(HDClock()>=deadline){errno=ETIMEDOUT;return NO;}
        ssize_t count=writing?send(fd,cursor,size,MSG_DONTWAIT):recv(fd,cursor,size,MSG_DONTWAIT);
        if(count>0){cursor+=count;size-=(size_t)count;continue;}
        if(!count){errno=EPIPE;return NO;}
        if(errno==EINTR)continue;
        if(errno!=EAGAIN && errno!=EWOULDBLOCK)return NO;
        struct pollfd event={.fd=fd,.events=writing?POLLOUT:POLLIN};
        int ready=poll(&event,1,50);
        if(ready<0 && errno!=EINTR)return NO;
        if(event.revents&POLLNVAL){errno=EBADF;return NO;}
    }
    // The last nonblocking syscall can return after scheduling has consumed
    // the remaining budget. A complete message still needs the same deadline
    // check; the outer response wait must not grant this transfer extra time.
    if(hdSignal){errno=EINTR;return NO;}
    if(HDClock()>=deadline){errno=ETIMEDOUT;return NO;}
    return YES;
}
static void HDKill(pid_t pid){kill(-pid,SIGKILL);kill(pid,SIGKILL);}
static void HDReapChild(pid_t pid,int *status){
    for(;;){
        pid_t result=waitpid(pid,status,0);
        if(result<0 && errno==EINTR)continue;
        // A traced stop can be reported without WUNTRACED. SIGKILL has
        // already been sent by the caller; keep waiting for actual termination.
        if(result==pid && !WIFEXITED(*status) && !WIFSIGNALED(*status))continue;
        return;
    }
}
static int HDDrainDiagnostics(int fd,NSMutableData *diagnostics){
    // Continue draining after the retained prefix is full, without letting a noisy
    // child prevent the supervisor from checking its deadline or cancellation.
    if(fd<0)return 0;
    char bytes[4096];size_t drained=0;
    while(drained<256u*1024u){
        ssize_t count=read(fd,bytes,sizeof(bytes));
        if(count<0){
            int saved=errno;
            if(saved==EINTR){if(!hdSignal)continue;return 0;}
            return saved==EAGAIN || saved==EWOULDBLOCK?0:saved;
        }
        if(!count)return 0;
        drained+=(size_t)count;
        NSUInteger remaining=32u*1024u-diagnostics.length;
        if(remaining)[diagnostics appendBytes:bytes length:MIN((NSUInteger)count,remaining)];
    }
    return 0;
}
static int HDWait(pid_t pid,NSTimeInterval timeout,int diagnosticFD,NSMutableData *diagnostics,NSError **error){
    double end=HDClock()+timeout;int status=0,diagnosticError=0;
    for(;;){
        diagnosticError=HDDrainDiagnostics(diagnosticFD,diagnostics);
        if(diagnosticError){
            // A failed pipe cannot be drained and may strand a chatty helper.
            // Preserve its already captured prefix, but never accept success
            // or leave that process running until the ordinary deadline.
            HDKill(pid);HDReapChild(pid,&status);break;
        }
        pid_t rc=waitpid(pid,&status,WNOHANG);
        if(rc==pid && (WIFEXITED(status) || WIFSIGNALED(status)))break;
        if(rc<0&&errno!=EINTR){if(error)*error=HDError(71,@(strerror(errno)));return 71;}
        if(hdSignal || HDClock()>=end){HDKill(pid);HDReapChild(pid,&status);if(error)*error=HDError(hdSignal?128+hdSignal:124,hdSignal?@"Export interrupted.":@"Child timed out; its process group was killed.");return hdSignal?128+hdSignal:124;}
        struct timespec delay={.tv_sec=0,.tv_nsec=50000000};nanosleep(&delay,NULL);
    }
    if(!diagnosticError)diagnosticError=HDDrainDiagnostics(diagnosticFD,diagnostics);
    if(hdSignal){if(error)*error=HDError(HDInterruptionStatus(),@"Export interrupted.");return HDInterruptionStatus();}
    if(diagnosticError){if(error)*error=HDError(74,[NSString stringWithFormat:@"Cannot read child diagnostics: %s",strerror(diagnosticError)]);return 74;}
    // waitpid may reap a success after draining diagnostics or scheduling has
    // consumed the remaining budget. The final drain is inside that same
    // deadline too. The child is already reaped here: never signal its old PID.
    if(HDClock()>=end){if(error)*error=HDError(124,@"Child completion arrived after its deadline.");return 124;}
    if(WIFSIGNALED(status)){int code=128+WTERMSIG(status);if(error)*error=HDError(code,[NSString stringWithFormat:@"Child terminated by signal %d.",WTERMSIG(status)]);return code;}
    int code=WIFEXITED(status)?WEXITSTATUS(status):70;
    if(code&&error)*error=HDError(code,[NSString stringWithFormat:@"Child exited with status %d.",code]);return code;
}
static int HDSpawn(NSString *tool,NSArray<NSString *> *arguments,NSArray<NSString *> *environment,BOOL injected,int diagnosticFD,pid_t *pid,NSError **error){
    char **argv=calloc(arguments.count+2,sizeof(char *)),**env=calloc(environment.count+1,sizeof(char *));
    if(!argv||!env){free(argv);free(env);if(error)*error=HDError(71,@"Out of memory.");return ENOMEM;}
    argv[0]=(char *)tool.fileSystemRepresentation;
    for(NSUInteger i=0;i<arguments.count;i++)argv[i+1]=(char *)arguments[i].UTF8String;
    for(NSUInteger i=0;i<environment.count;i++)env[i]=(char *)environment[i].UTF8String;
    int rc=0;
    // Persona spawn needs com.apple.private.persona-mgmt and a valid persona; when the kernel
    // refuses it (EPERM/EINVAL/ENOTSUP), retry once as root. The runtime dylib only reads ObjC metadata.
    for(int attempt=0;attempt<(injected?2:1);attempt++){
    if(hdSignal){rc=ECANCELED;goto done;}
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
    // Children cannot forge hdump's PROGRESS / OK / ERR protocol. Static helper
    // stderr goes to a private pipe and is included only in a sanitized failure.
    if(!rc)rc=posix_spawn_file_actions_addopen(&actions,STDOUT_FILENO,"/dev/null",O_WRONLY,0);
    if(!rc)rc=diagnosticFD>=0?posix_spawn_file_actions_adddup2(&actions,diagnosticFD,STDERR_FILENO):posix_spawn_file_actions_addopen(&actions,STDERR_FILENO,"/dev/null",O_WRONLY,0);
    if(!rc && hdSignal)rc=ECANCELED;
    if(!rc)rc=posix_spawn(pid,tool.fileSystemRepresentation,&actions,&attr,argv,env);
    posix_spawn_file_actions_destroy(&actions);posix_spawnattr_destroy(&attr);
    if(rc==202&&*pid>0){int status;HDReapChild(*pid,&status);*pid=0;} // RootHide hook killed the child after jbdSpawnPatchChild failed
    if(usePersona&&rc&&!hdSignal){fprintf(stderr,"hdump: persona spawn failed (rc=%d), retrying as root without persona\n",rc);continue;}
    break;
    }
    if(!rc && injected){
        // posix_spawn and the jailbreak hook may outlast a stop request. The
        // new child is still suspended; do not run its initializers after cancel.
        if(hdSignal)rc=ECANCELED;
        else if(kill(*pid,SIGCONT)!=0)rc=errno;
        if(rc){HDKill(*pid);int status;HDReapChild(*pid,&status);*pid=0;}
    }
done:
    free(argv);free(env);
    if(rc&&error)*error=hdSignal?HDError(HDInterruptionStatus(),@"Export interrupted before child launch."):HDError(71,[NSString stringWithFormat:@"Cannot spawn %@: rc=%d (%@)",tool,rc,rc==202?@"RootHide jbdSpawnPatchChild failed; check jailbreakd log":@(strerror(rc))]);return rc;
}
int HDRunTool(NSString *tool,NSArray<NSString *> *arguments,NSArray<NSString *> *environment,NSTimeInterval timeout,NSError **error){
    if(hdSignal){if(error)*error=HDError(HDInterruptionStatus(),@"Export interrupted before helper launch.");return HDInterruptionStatus();}
    int channel[2];
    if(pipe(channel)!=0){if(error)*error=HDError(71,@(strerror(errno)));return 71;}
    // Keep the pipe above stdio so the child's /dev/null actions cannot overwrite it.
    for(int i=0;i<2;i++){
        int high=fcntl(channel[i],F_DUPFD_CLOEXEC,3);
        if(high<0){int saved=errno;close(channel[0]);close(channel[1]);if(error)*error=HDError(71,@(strerror(saved)));return 71;}
        close(channel[i]);channel[i]=high;
    }
    int flags=fcntl(channel[0],F_GETFL);
    if(flags<0 || fcntl(channel[0],F_SETFL,flags|O_NONBLOCK)<0){int saved=errno;close(channel[0]);close(channel[1]);if(error)*error=HDError(71,@(strerror(saved)));return 71;}
    pid_t pid=0;int spawned=HDSpawn(tool,arguments,environment,NO,channel[1],&pid,error);
    close(channel[1]);
    if(spawned){close(channel[0]);return hdSignal?HDInterruptionStatus():71;}
    NSMutableData *diagnostics=[NSMutableData data];
    int code=HDWait(pid,timeout,channel[0],diagnostics,error);close(channel[0]);
    if(code && error && diagnostics.length){
        NSString *text=[[NSString alloc] initWithData:diagnostics encoding:NSUTF8StringEncoding];
        // The retained 32 KiB prefix may end inside a multibyte UTF-8 scalar.
        // Keep its valid prefix instead of decoding all preceding Chinese text
        // as Latin-1. An internal encoding error still uses the fallback below.
        if(!text && diagnostics.length==32u*1024u)
            for(NSUInteger tail=1;tail<=3 && !text;tail++)
                text=[[NSString alloc] initWithBytes:diagnostics.bytes length:diagnostics.length-tail encoding:NSUTF8StringEncoding];
        if(!text)text=[[NSString alloc] initWithData:diagnostics encoding:NSISOLatin1StringEncoding];
        // Remove terminal colour sequences, then flatten control characters before
        // including the prefix inside hdump's own single ERR record.
        text=[text stringByReplacingOccurrencesOfString:@"\033\\[[0-?]*[ -/]*[@-~]" withString:@"" options:NSRegularExpressionSearch range:NSMakeRange(0,text.length)];
        text=[HDProtocolText(text) stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if(text.length)*error=HDError(code,[NSString stringWithFormat:@"%@: %@ — %@",tool.lastPathComponent,(*error).localizedDescription?:@"Helper failed",text]);
    }
    return code;
}
static NSString *HDContainerOutput(NSDictionary *job){
    NSString *bundleID=HDAppBundleIDForExecutable(job[@"executable"]);
    NSString *container=bundleID?HDAppDataContainer(bundleID):nil;
    return container?HDHostPath([container stringByAppendingPathComponent:[@"tmp/hdump-" stringByAppendingString:job[@"token"]]]):nil;
}
// Both sides are pinned directory descriptors. Never follow target-generated symlinks
// or write output with the root supervisor's credentials.
static BOOL HDCopyMobileEntry(int source,int destination,const char *name,unsigned depth,NSError **error){
    if(HDInterrupted()){if(error)*error=HDError(HDInterruptionStatus(),@"Export interrupted.");return NO;}
    struct stat st;
    if(depth>64 || fstatat(source,name,&st,AT_SYMLINK_NOFOLLOW)!=0){
        if(error)*error=HDError(74,depth>64?@"Runtime output nesting exceeds 64 directories.":@(strerror(errno)));return NO;
    }
    if(S_ISDIR(st.st_mode)){
        int input=openat(source,name,O_RDONLY|O_DIRECTORY|O_CLOEXEC|O_NOFOLLOW),output=-1;BOOL ok=NO;
        if(input>=0 && (mkdirat(destination,name,0755)==0 || errno==EEXIST)){
            output=openat(destination,name,O_RDONLY|O_DIRECTORY|O_CLOEXEC|O_NOFOLLOW);
            if(output>=0 && fstat(output,&st)==0 && st.st_uid==HD_MOBILE_UID && st.st_gid==HD_MOBILE_GID){
                int scan=dup(input);DIR *walk=scan>=0?fdopendir(scan):NULL;
                if(!walk){if(scan>=0)close(scan);}
                else{
                    ok=YES;
                    for(;;){
                        errno=0;struct dirent *entry=readdir(walk);
                        if(!entry){if(errno)ok=NO;break;}
                        if(strcmp(entry->d_name,".")==0 || strcmp(entry->d_name,"..")==0)continue;
                        if(!HDCopyMobileEntry(input,output,entry->d_name,depth+1,error)){ok=NO;break;}
                    }
                    closedir(walk);
                }
            }
        }
        int saved=errno;if(input>=0)close(input);if(output>=0)close(output);
        if(!ok && error && !*error)*error=HDError(74,[NSString stringWithFormat:@"Cannot collect runtime directory %s: %s",name,strerror(saved)]);
        return ok;
    }
    if(!S_ISREG(st.st_mode)){if(error)*error=HDError(74,@"Runtime output contains a symlink or special file.");return NO;}
    int input=openat(source,name,O_RDONLY|O_CLOEXEC|O_NOFOLLOW|O_NONBLOCK),output=-1;BOOL ok=NO;
    struct stat opened;
    if(input>=0 && fstat(input,&opened)==0 && S_ISREG(opened.st_mode) && opened.st_size>=0 && opened.st_dev==st.st_dev && opened.st_ino==st.st_ino && opened.st_size==st.st_size){
        // Replace stale regular output with a new inode. unlinkat never follows a final symlink.
        if(unlinkat(destination,name,0)==0 || errno==ENOENT)
            output=openat(destination,name,O_WRONLY|O_CREAT|O_EXCL|O_CLOEXEC|O_NOFOLLOW,0644);
        if(output>=0){
            ok=YES;char bytes[65536];off_t remaining=opened.st_size;
            // The target has exited. Copy exactly the observed snapshot instead
            // of following an unexpectedly growing file without a bound.
            while(remaining>0){
                if(HDInterrupted()){ok=NO;errno=ECANCELED;break;}
                ssize_t count=read(input,bytes,(size_t)MIN(remaining,(off_t)sizeof(bytes)));
                if(count<0 && errno==EINTR)continue;
                if(count<=0){if(!count)errno=EIO;ok=NO;break;}
                if(!HDTransfer(output,bytes,(size_t)count,YES)){ok=NO;break;}
                remaining-=(off_t)count;
            }
            if(ok){
                char extra;ssize_t count;do{count=read(input,&extra,1);}while(count<0 && errno==EINTR && !HDInterrupted());
                struct stat finished;
                if(count!=0 || fstat(input,&finished)!=0 || finished.st_size!=opened.st_size){if(count>=0)errno=EIO;ok=NO;}
            }
        }
    }else if(input>=0)errno=EIO;
    int saved=errno;if(input>=0)close(input);if(output>=0 && close(output)!=0){ok=NO;saved=errno;}
    if(!ok && error)*error=HDError(HDInterrupted()?HDInterruptionStatus():74,HDInterrupted()?@"Export interrupted.":[NSString stringWithFormat:@"Cannot collect runtime file %s: %s",name,strerror(saved)]);
    return ok;
}
BOOL HDCollectContainerOutput(NSDictionary *job,NSError **error){
    if(getuid()!=HD_MOBILE_UID || geteuid()!=HD_MOBILE_UID || getgid()!=HD_MOBILE_GID || getegid()!=HD_MOBILE_GID){if(error)*error=HDError(77,@"Container output collection requires mobile:mobile.");return NO;}
    NSString *base=HDContainerOutput(job);if(!base)return YES;
    int source=open(base.fileSystemRepresentation,O_RDONLY|O_DIRECTORY|O_CLOEXEC|O_NOFOLLOW);
    if(source<0){if(errno==ENOENT)return YES;if(error)*error=HDError(74,@(strerror(errno)));return NO;}
    NSString *session=HDHostPath(job[@"session"]);
    int destination=open(session.stringByDeletingLastPathComponent.fileSystemRepresentation,O_RDONLY|O_DIRECTORY|O_CLOEXEC|O_NOFOLLOW);
    int sourceSession=-1,targetSession=-1;BOOL ok=destination>=0;
    if(!ok && error)*error=HDError(74,@(strerror(errno)));
    if(ok){
        sourceSession=openat(source,"session",O_RDONLY|O_DIRECTORY|O_CLOEXEC|O_NOFOLLOW);
        targetSession=open(session.fileSystemRepresentation,O_RDONLY|O_DIRECTORY|O_CLOEXEC|O_NOFOLLOW);
        ok=sourceSession>=0 && targetSession>=0;
        if(!ok && error)*error=HDError(74,@"Runtime container is missing its session directory.");
    }
    // Copy terminal status before potentially incomplete image data. A timeout
    // remains available to the caller even if collecting those headers fails.
    for(NSString *leaf in @[@".terminal",@"progress.json",@"summary.json",@"done.json"]){
        if(!ok)break;struct stat st;
        if(fstatat(sourceSession,leaf.fileSystemRepresentation,&st,AT_SYMLINK_NOFOLLOW)!=0 && errno==ENOENT)continue;
        ok=HDCopyMobileEntry(sourceSession,targetSession,leaf.fileSystemRepresentation,0,error);
    }
    // Only copy precomputed image folders and protocol state; no arbitrary leaves.
    for(NSDictionary *request in job[@"requests"]){
        if(!ok)break;NSString *leaf=[request[@"output"] lastPathComponent];struct stat st;
        if(fstatat(source,leaf.fileSystemRepresentation,&st,AT_SYMLINK_NOFOLLOW)!=0 && errno==ENOENT)continue;
        ok=HDCopyMobileEntry(source,destination,leaf.fileSystemRepresentation,0,error);
    }
    if(sourceSession>=0)close(sourceSession);if(targetSession>=0)close(targetSession);
    if(destination>=0)close(destination);close(source);
    if(ok){
        NSError *failure=nil;ok=[NSFileManager.defaultManager removeItemAtPath:base error:&failure];
        if(!ok && error)*error=HDError(74,[NSString stringWithFormat:@"Cannot remove collected runtime container directory %@: %@",base,failure.localizedDescription?:@"Removal failed."]);
    }
    return ok;
}
// The supervisor sees the real root filesystem; tweak and request paths live under jbroot.
static NSString *HDRequestsDirectoryPath(void){return HDJBPath(HD_REQUESTS_DIRECTORY);}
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
static BOOL HDFBSDirectorySecure(NSString *path,BOOL missingAllowed,NSError **error){
    // TweakInject may be a root-managed compatibility symlink; inspect the opened
    // directory's owner/mode, not the link's mode. Requests never need such a link.
    int flags=O_RDONLY|O_DIRECTORY|O_CLOEXEC|O_NONBLOCK;
    if([path isEqualToString:HDRequestsDirectory])flags|=O_NOFOLLOW;
    int fd=open(path.fileSystemRepresentation,flags);
    if(fd<0){if(missingAllowed && errno==ENOENT)return YES;if(error)*error=HDError(74,@(strerror(errno)));return NO;}
    struct stat st;BOOL safe=fstat(fd,&st)==0 && S_ISDIR(st.st_mode) && st.st_uid==0 && !(st.st_mode&0022);close(fd);
    if(!safe && error)*error=HDError(77,@"FrontBoard state/tweak directories must be root-owned and not writable by group or other users.");return safe;
}
static BOOL HDPrepareRequestsDirectory(NSError **error){
    NSString *installed=HDJBPath("/usr/lib/hdump");
    if(!installed || !HDFBSDirectorySecure(installed,NO,error))return NO;
    int parent=open(installed.fileSystemRepresentation,O_RDONLY|O_DIRECTORY|O_CLOEXEC|O_NOFOLLOW);
    if(parent<0){if(error)*error=HDError(74,@(strerror(errno)));return NO;}
    BOOL ok=mkdirat(parent,"requests",0755)==0 || errno==EEXIST;
    int requests=ok?openat(parent,"requests",O_RDONLY|O_DIRECTORY|O_CLOEXEC|O_NOFOLLOW):-1;
    struct stat st;
    ok=requests>=0 && fstat(requests,&st)==0 && S_ISDIR(st.st_mode) && st.st_uid==0 && !(st.st_mode&0022) && fchown(requests,0,0)==0 && fchmod(requests,0755)==0;
    int saved=errno;if(requests>=0)close(requests);close(parent);
    if(!ok && error)*error=HDError(77,[NSString stringWithFormat:@"Cannot prepare root-owned FrontBoard requests: %s",strerror(saved)]);return ok;
}
static int HDLockFrontBoard(NSError **error){
    NSString *installed=HDJBPath("/usr/lib/hdump");
    if(!installed || !HDFBSDirectorySecure(installed,NO,error))return -1;
    NSString *path=HDJBPath("/usr/lib/hdump/.frontboard.lock");
    if(!path){if(error)*error=HDError(69,@"Cannot resolve the RootHide runtime directory.");return -1;}
    int fd=open(path.fileSystemRepresentation,O_RDWR|O_CREAT|O_CLOEXEC|O_NOFOLLOW|O_NONBLOCK,0600);
    struct stat st;
    if(fd<0 || fstat(fd,&st)!=0 || !S_ISREG(st.st_mode) || st.st_uid!=0 || st.st_nlink!=1 || (st.st_mode&0777)!=0600){
        if(fd>=0)close(fd);if(error)*error=HDError(77,@"FrontBoard lock must be a root-owned 0600 regular file.");return -1;
    }
    if(flock(fd,LOCK_EX|LOCK_NB)!=0){
        int saved=errno;close(fd);
        if(error)*error=HDError(75,saved==EWOULDBLOCK?@"Another FrontBoard export is running. Retry after it finishes.":@(strerror(saved)));return -1;
    }
    return fd;
}
static BOOL HDCleanupFrontBoardJob(NSError **error){
    NSFileManager *fm=NSFileManager.defaultManager;NSError *failure=nil;
    NSString *requests=HDRequestsDirectory,*tweaks=HDTweaksDirectory;
    if(!requests || !tweaks){if(error)*error=HDError(69,@"Cannot resolve RootHide request/tweak directories.");return NO;}
    for(NSString *directory in @[requests,tweaks]){
        if(!HDFBSDirectorySecure(directory,YES,&failure))continue;
        struct stat st;
        if(lstat(directory.fileSystemRepresentation,&st)!=0){if(errno!=ENOENT && !failure)failure=HDError(74,@(strerror(errno)));continue;}
        NSError *readError=nil;NSArray *leaves=[fm contentsOfDirectoryAtPath:directory error:&readError];
        if(!leaves){if(!failure)failure=HDError(74,[NSString stringWithFormat:@"Cannot read FrontBoard state directory %@: %@",directory,readError.localizedDescription?:@"Read failed."]);continue;}
        for(NSString *leaf in leaves){
            if([directory isEqualToString:tweaks] && ![@[[HDTweakName stringByAppendingString:@".dylib"],[HDTweakName stringByAppendingString:@".plist"]] containsObject:leaf])continue;
            if([directory isEqualToString:requests] && ![leaf.pathExtension isEqualToString:@"json"])continue;
            NSError *removeError=nil;NSString *path=[directory stringByAppendingPathComponent:leaf];
            if(![fm removeItemAtPath:path error:&removeError] && !failure)failure=HDError(74,[NSString stringWithFormat:@"Cannot remove FrontBoard state file %@: %@",path,removeError.localizedDescription?:@"Removal failed."]);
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
    NSError *failure=nil;
    id images=[NSJSONSerialization JSONObjectWithData:[json dataUsingEncoding:NSUTF8StringEncoding] options:0 error:&failure];
    if(![images isKindOfClass:NSArray.class]){if(error)*error=HDError(65,[NSString stringWithFormat:@"Invalid FrontBoard image requests: %@",failure.localizedDescription?:@"Expected an array."]);return NO;}
    if(!HDPrepareRequestsDirectory(error))return NO;
    NSString *request=[HDRequestsDirectory stringByAppendingPathComponent:[bundleID stringByAppendingString:@".json"]];
    if(!HDWriteJSON(@{@"token":job[@"token"],@"session":job[@"session"],@"images":images,@"created":@((long long)time(NULL))},request,error) || !HDFBSAttributes(request,0644,0,0,error))return NO;
    BOOL tweakDir=NO;if(![fm fileExistsAtPath:HDTweaksDirectory isDirectory:&tweakDir] || !tweakDir){if(error)*error=HDError(69,[@"Tweak loader directory not found: " stringByAppendingString:HDTweaksDirectory?:@"(jbroot unavailable)"]);return NO;}
    if(!HDFBSDirectorySecure(HDTweaksDirectory,NO,error))return NO;
    NSString *dylib=[HDTweaksDirectory stringByAppendingPathComponent:[HDTweakName stringByAppendingString:@".dylib"]];
    NSString *filter=[HDTweaksDirectory stringByAppendingPathComponent:[HDTweakName stringByAppendingString:@".plist"]];
    // Copy bytes so even a source symlink produces a regular, independently removable dylib.
    NSString *source=HDHostPath(runtime);
    NSData *library=[NSData dataWithContentsOfFile:source options:0 error:&failure];
    if(!library){if(error)*error=HDError(74,[NSString stringWithFormat:@"Cannot read FrontBoard runtime %@: %@",source,failure.localizedDescription?:@"Read failed."]);return NO;}
    if(![library writeToFile:dylib options:NSDataWritingAtomic error:&failure]){if(error)*error=HDError(74,[NSString stringWithFormat:@"Cannot write FrontBoard runtime %@: %@",dylib,failure.localizedDescription?:@"Write failed."]);return NO;}
    if(!HDFBSAttributes(dylib,0644,0,0,error))return NO;
    NSData *plist=[NSPropertyListSerialization dataWithPropertyList:@{@"Filter":@{@"Bundles":@[bundleID]}} format:NSPropertyListXMLFormat_v1_0 options:0 error:&failure];
    if(!plist){if(error)*error=HDError(65,[NSString stringWithFormat:@"Cannot encode FrontBoard filter: %@",failure.localizedDescription?:@"Invalid property list."]);return NO;}
    if(![plist writeToFile:filter options:NSDataWritingAtomic error:&failure]){if(error)*error=HDError(74,[NSString stringWithFormat:@"Cannot write FrontBoard filter %@: %@",filter,failure.localizedDescription?:@"Write failed."]);return NO;}
    return HDFBSAttributes(filter,0644,0,0,error);
}
static BOOL HDFrontBoardOutputSettled(pid_t *pid,BOOL marker,double now,double *settledAt,BOOL *exitObserved){
    // A terminal record permits no-PID collection. Continue waiting for an
    // observable target's exit before copying its provisional summary/done.
    if(*pid>0){
        if(kill(*pid,0)<0 && errno==ESRCH){
            // Relinquish the identity on the first confirmed exit, before the
            // grace or a deadline/cancellation can return to caller cleanup.
            // A reused PID must never be probed or killed as our target.
            *pid=0;*exitObserved=YES;*settledAt=now;
        }else{*settledAt=0;return NO;}
    }
    BOOL stopped=*exitObserved || marker;
    if(!stopped){*settledAt=0;return NO;}
    // A confirmed exit keeps its grace even without a marker; the worker will
    // diagnose missing completion. If launch never yielded a PID, a vanished
    // marker still resets that independent fallback's grace.
    if(!*settledAt)*settledAt=now;
    return now-*settledAt>=1;
}
// -1 stops waiting (cancelled/expired), 0 waits again, 1 permits collection.
static int HDFrontBoardWaitStep(pid_t *pid,BOOL marker,double deadline,double *settledAt,BOOL *exitObserved){
    BOOL settled=HDFrontBoardOutputSettled(pid,marker,HDClock(),settledAt,exitObserved);
    if(HDInterrupted() || HDClock()>=deadline)return -1;
    return settled?1:0;
}
static BOOL HDRunFrontBoardJob(NSString *bundleID,NSDictionary *job,NSString *runtime,NSString *json,NSError **error){
    int lock=HDLockFrontBoard(error);if(lock<0)return NO;
    pid_t pid=0;BOOL ok=NO;
    @try{
        if(!HDCleanupFrontBoardJob(error))return NO;
        if(hdSignal){if(error)*error=HDError(128+hdSignal,@"Export interrupted.");return NO;}
        if(!HDPrepareFrontBoardJob(bundleID,job,runtime,json,error))return NO;
        if(hdSignal){if(error)*error=HDError(128+hdSignal,@"Export interrupted.");return NO;}
        // Also ask dyld directly: apps with tweak injection disabled never see TweakInject,
        // but FrontBoard debug environments can still carry DYLD_INSERT_LIBRARIES.
        NSString *injected=[HDTweaksDirectory stringByAppendingPathComponent:[HDTweakName stringByAppendingString:@".dylib"]];
        if(!HDLaunchAppViaFBS(bundleID,@{@"DYLD_INSERT_LIBRARIES":injected},&pid,error))return NO;
        NSString *container=nil,*base=nil;double end=HDClock()+60,exitedAt=0;BOOL finished=NO,exitObserved=NO;
        for(;;){
            if(hdSignal)break;
            if(!container)container=HDAppDataContainer(bundleID);
            BOOL marker=NO;
            if(container){
                base=HDHostPath([container stringByAppendingPathComponent:[NSString stringWithFormat:@"tmp/hdump-%@",job[@"token"]]]);
                NSString *terminal=[base stringByAppendingPathComponent:@"session/.terminal"];
                marker=([NSFileManager.defaultManager fileExistsAtPath:[terminal stringByAppendingPathComponent:@"complete.json"]] && [NSFileManager.defaultManager fileExistsAtPath:[terminal stringByAppendingPathComponent:@"checked.json"]]) || [NSFileManager.defaultManager fileExistsAtPath:[terminal stringByAppendingPathComponent:@"timeout.json"]];
            }
            // Container reads, the PID probe and scheduling all consume this
            // same 60 s window. Do not accept a late stable completion first.
            int state=HDFrontBoardWaitStep(&pid,marker,end,&exitedAt,&exitObserved);
            if(state<0)break;
            if(state>0){finished=YES;break;}
            struct timespec delay={.tv_sec=0,.tv_nsec=50000000};nanosleep(&delay,NULL);
        }
        if(pid>0){kill(pid,SIGKILL);pid=0;}
        if(hdSignal || !finished){
            BOOL started=base && [NSFileManager.defaultManager fileExistsAtPath:base];
            NSString *message=hdSignal?@"Export interrupted.":(started?@"FrontBoard-launched app did not finish launch and metadata export within 60 seconds.":[NSString stringWithFormat:@"HeaderDump runtime was not loaded into %@. Enable tweak injection for this app in your jailbreak manager, or use --mode ipsw.",bundleID]);
            if(error)*error=HDError(hdSignal?128+hdSignal:124,message);return NO;
        }
        // The unprivileged worker collects the container after this reply.
        ok=YES;
    }@finally{
        if(pid>0)kill(pid,SIGKILL);
        NSError *cleanupError=nil;
        if(!HDCleanupFrontBoardJob(&cleanupError)){if(error && !*error)*error=cleanupError;ok=NO;}
        // Keep the lock inode: unlinking it would let another caller lock a different file.
        flock(lock,LOCK_UN);close(lock);
    }
    return ok;
}
static NSString *const HDExtensionLaunchUnavailableKey=@"HDExtensionLaunchUnavailable";
BOOL HDExecutableIsExtension(NSString *executable){
    return [executable.stringByDeletingLastPathComponent.pathExtension.lowercaseString isEqualToString:@"appex"];
}
BOOL HDInjectionFailureMaySkipExtension(NSError *error){
    return [error.domain isEqualToString:@"HeaderDump"] && [error.userInfo[HDExtensionLaunchUnavailableKey] boolValue];
}
enum {HDReplyExtensionUnavailable=1};
typedef struct {int32_t code;uint32_t flags;char message[1024];} HDReply;
typedef struct {uint32_t index;unsigned char digest[CC_SHA256_DIGEST_LENGTH];} HDJobRequest;
static BOOL HDJobDigest(NSDictionary *job,unsigned char digest[CC_SHA256_DIGEST_LENGTH],NSError **error){
    NSData *data=[NSJSONSerialization dataWithJSONObject:job options:NSJSONWritingSortedKeys error:error];
    if(!data || data.length>UINT32_MAX){if(error && !*error)*error=HDError(65,@"Injection plan exceeds the digest limit.");return NO;}
    CC_SHA256(data.bytes,(CC_LONG)data.length,digest);return YES;
}
static BOOL HDReadReply(int channel,NSError **error){
    HDReply reply={0};
    if(!HDSocketTransfer(channel,&reply,sizeof reply,NO,1)){if(error)*error=HDError(hdSignal?128+hdSignal:71,@"Root supervisor reply interrupted or incomplete.");return NO;}
    reply.message[sizeof reply.message-1]=0;
    if(reply.code<0 || reply.code>255 || (reply.flags&~HDReplyExtensionUnavailable) || (reply.flags && reply.code!=69 && reply.code!=71)){
        if(error)*error=HDError(71,@"Root supervisor returned an invalid result.");return NO;
    }
    if(reply.code){
        NSString *message=[[NSString alloc] initWithBytes:reply.message length:strlen(reply.message) encoding:NSUTF8StringEncoding]?:@"Injection launch failed.";
        if(error)*error=[NSError errorWithDomain:@"HeaderDump" code:reply.code userInfo:@{NSLocalizedDescriptionKey:message,HDExtensionLaunchUnavailableKey:@((reply.flags&HDReplyExtensionUnavailable)!=0)}];return NO;
    }return YES;
}
BOOL HDRequestFinalization(int channel,NSError **error){
    HDJobRequest request={.index=UINT32_MAX};
    if(!HDSocketTransfer(channel,&request,sizeof request,YES,1)){if(error)*error=HDError(hdSignal?128+hdSignal:71,@"Cannot request export finalization.");return NO;}
    struct pollfd event={.fd=channel,.events=POLLIN};double deadline=HDClock()+2;
    while(!hdSignal && HDClock()<deadline){
        int ready=poll(&event,1,50);
        if(ready<0 && errno==EINTR)continue;
        if(hdSignal)break;
        if(ready<0){int saved=errno;if(error)*error=HDError(71,[NSString stringWithFormat:@"Cannot wait for export finalization response: %s",strerror(saved)]);return NO;}
        // A reply can become readable after this poll consumed the last of the
        // budget. Check before accepting it, just as injection replies do.
        if(HDClock()>=deadline)break;
        if(event.revents&POLLIN){
            BOOL ok=HDReadReply(channel,error);
            // Completing a stream reply can itself wait after poll readiness.
            if(hdSignal || HDClock()>=deadline)break;
            return ok;
        }
        if(event.revents&(POLLHUP|POLLERR|POLLNVAL))break;
    }
    BOOL timedOut=HDClock()>=deadline;
    if(error)*error=HDError(hdSignal?128+hdSignal:(timedOut?124:71),hdSignal?@"Export finalization response interrupted.":(timedOut?@"Export finalization response timed out.":@"Export finalization response disconnected."));return NO;
}
BOOL HDRequestInjectedJob(int channel,NSUInteger index,NSDictionary *job,NSError **error){
    HDJobRequest request={.index=(uint32_t)index};
    if(!HDJobDigest(job,request.digest,error))return NO;
    if(!HDSocketTransfer(channel,&request,sizeof request,YES,1)){if(error)*error=HDError(hdSignal?128+hdSignal:71,@"Root supervisor request interrupted or disconnected.");return NO;}
    // FrontBoard may spend 25 s submitting launch, then the target waits for
    // startup before its background metadata budget. Keep IPC outside both.
    NSUInteger previous=NSUIntegerMax;NSString *previousItem=nil;double deadline=HDClock()+100;
    NSString *container=HDContainerOutput(job);
    for(;;){
        struct pollfd p={.fd=channel,.events=POLLIN};int ready=poll(&p,1,100);
        if(ready<0 && errno==EINTR && !hdSignal)continue;
        if(hdSignal){if(error)*error=HDError(HDInterruptionStatus(),@"Injection response interrupted.");return NO;}
        if(ready<0){int saved=errno;if(error)*error=HDError(71,[NSString stringWithFormat:@"Cannot wait for injection response: %s",strerror(saved)]);return NO;}
        if(HDClock()>=deadline){if(error)*error=HDError(124,@"Injection response timed out.");return NO;}
        // Only the mobile worker reads files controlled by the injected process.
        id progress=HDReadJSON([HDHostPath(job[@"session"]) stringByAppendingPathComponent:@"progress.json"]);
        if(!progress){
            if(!container)container=HDContainerOutput(job);
            if(container)progress=HDReadJSON([container stringByAppendingPathComponent:@"session/progress.json"]);
        }
        if([progress isKindOfClass:NSDictionary.class] && [progress[@"done"] isKindOfClass:NSNumber.class] && [progress[@"total"] isKindOfClass:NSNumber.class] && [progress[@"item"] isKindOfClass:NSString.class] && CFGetTypeID((__bridge CFTypeRef)progress[@"done"])!=CFBooleanGetTypeID() && CFGetTypeID((__bridge CFTypeRef)progress[@"total"])!=CFBooleanGetTypeID()){
            NSUInteger total=[job[@"requests"] count];double value=[progress[@"done"] doubleValue];
            NSString *item=progress[@"item"];
            // Validate before converting: unsignedIntegerValue truncates
            // fractions and accepts JSON booleans as plausible image counts.
            BOOL valid=value>=0 && value<=(double)total && value==(double)(NSUInteger)value && [progress[@"total"] doubleValue]==(double)total;
            // Finishing one image and starting the next share the same count.
            // Forward the changed item too, or the UI stays on the old image.
            if(valid && ((NSUInteger)value!=previous || ![item isEqualToString:previousItem])){
                NSUInteger done=(NSUInteger)value;
                previous=done;previousItem=[item copy];HDSetProgress([job[@"base"] unsignedIntegerValue]+done,[job[@"total"] unsignedIntegerValue],item);
            }
        }
        // Reading a progress snapshot can outlast the budget after poll. Do
        // not let an already-readable reply bypass that same absolute limit.
        if(hdSignal){if(error)*error=HDError(HDInterruptionStatus(),@"Injection response interrupted.");return NO;}
        if(HDClock()>=deadline){if(error)*error=HDError(124,@"Injection response timed out.");return NO;}
        if(p.revents&POLLIN)break;
        if(p.revents&(POLLHUP|POLLERR|POLLNVAL)){if(error)*error=HDError(71,@"Root supervisor disconnected.");return NO;}
    }
    BOOL ok=HDReadReply(channel,error);
    if(hdSignal){if(error)*error=HDError(HDInterruptionStatus(),@"Injection response interrupted.");return NO;}
    if(HDClock()>=deadline){if(error)*error=HDError(124,@"Injection response timed out.");return NO;}
    return ok;
}
int HDSupervise(pid_t worker,int channel,NSArray<NSDictionary *> *jobs,NSString *runtime,NSString *launcher,NSTimeInterval workerTimeout){
    NSUInteger nextJob=0;int status=0,pollError=0;double interruptedAt=0,channelClosedAt=0;BOOL disconnectedStalled=NO;
    double deadline=workerTimeout>0?HDClock()+workerTimeout:0;BOOL timedOut=NO,completionLate=NO,channelOpen=YES,protocolFailed=NO,finalizing=NO;
    if(geteuid()==0){
        gid_t group=HD_MOBILE_GID;
        if(setgroups(1,&group)!=0){
            kill(worker,SIGKILL);HDReapChild(worker,&status);
            close(channel);fprintf(stderr,"ERR Cannot restrict supervisor supplementary groups.\n");return 77;
        }
    }
    @try{for(;;){
        double now=HDClock();
        if(deadline && now>=deadline)timedOut=YES;
        if(hdSignal || timedOut){
            if(!interruptedAt)interruptedAt=now;
            if(now-interruptedAt>1)HDKill(worker);else kill(worker,SIGTERM);
        }
        pid_t done=waitpid(worker,&status,WNOHANG);
        if(done==worker && (WIFEXITED(status) || WIFSIGNALED(status))){
            // Scheduling or waitpid itself can consume the remaining metadata
            // or finalization window. This PID is already reaped: reject the
            // late result without sending it another termination signal.
            if(deadline && HDClock()>=deadline){completionLate=!timedOut;timedOut=YES;}
            break;
        }
        if(done<0&&errno!=EINTR){fprintf(stderr,"ERR Cannot wait for output worker.\n");return 71;}
        // close(3) precedes the worker's normal return. Give that return a short
        // grace period, but do not wait forever on a disconnected app/ipsw worker.
        if(channelClosedAt && now-channelClosedAt>=1){disconnectedStalled=YES;HDKill(worker);}
        struct pollfd p={.fd=channelOpen?channel:-1,.events=POLLIN};int ready=poll(&p,1,100);
        if(ready<0&&errno==EINTR)continue;
        if(ready<0){
            // A failed monitor cannot safely serve further worker requests.
            // Do not keep sending SIGTERM to a worker that may ignore it while
            // an unbounded app/ipsw plan has no overall deadline yet.
            pollError=errno?:EIO;HDKill(worker);
            HDReapChild(worker,&status);break;
        }
        if(!(p.revents&POLLIN)){
            if(p.revents&(POLLHUP|POLLERR|POLLNVAL)){channelOpen=NO;channelClosedAt=HDClock();}
            continue;
        }
        // Unix sockets can report POLLIN for EOF. A zero-byte peek is a clean
        // close, while a nonempty prefix still has to form a complete request.
        char first;ssize_t available=recv(channel,&first,1,MSG_PEEK|MSG_DONTWAIT);
        if(!available){channelOpen=NO;channelClosedAt=HDClock();continue;}
        if(available<0 && (errno==EINTR || errno==EAGAIN || errno==EWOULDBLOCK))continue;
        HDJobRequest request={0};
        if(available<0 || !HDSocketTransfer(channel,&request,sizeof request,NO,1)){
            protocolFailed=YES;HDKill(worker);
            HDReapChild(worker,&status);break;
        }
        NSError *error=nil;HDReply reply={0};BOOL launchUnavailable=NO;
        uint32_t index=request.index;BOOL finalizationRequest=index==UINT32_MAX;
        if(finalizationRequest){
            unsigned char zero[CC_SHA256_DIGEST_LENGTH]={0};
            if(finalizing || timedOut || (deadline && HDClock()>=deadline) || nextJob!=jobs.count || memcmp(request.digest,zero,sizeof(zero))!=0)error=HDError(77,@"Invalid or expired export finalization transition.");
            else{finalizing=YES;deadline=HDClock()+300;}
        }
        else if(finalizing || index!=nextJob || index>=jobs.count)error=HDError(77,@"Invalid injection job index.");
        else {
            NSDictionary *job=jobs[index];unsigned char digest[CC_SHA256_DIGEST_LENGTH];
            if(!HDJobDigest(job,digest,&error) || memcmp(digest,request.digest,sizeof(digest))!=0){
                if(!error)error=HDError(65,@"Application images changed between supervisor and worker. Retry the export.");
            }
        }
        if(!error && !finalizationRequest){
            nextJob++;NSDictionary *job=jobs[index];
            NSData *data=[NSJSONSerialization dataWithJSONObject:job[@"requests"] options:0 error:&error];
            NSString *json=data?[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding]:nil;
            if(data.length>128*1024)error=HDError(65,@"Image request exceeds environment limit.");
            if(!error){
                NSArray *env=@[@"PATH=/usr/bin:/bin:/usr/sbin:/sbin",@"HOME=/var/mobile",@"USER=mobile",@"LOGNAME=mobile",@"TMPDIR=/var/mobile/Library/Caches",[NSString stringWithFormat:@"DYLD_INSERT_LIBRARIES=%@",runtime],[NSString stringWithFormat:@"HDUMP_OUT=%@",job[@"session"]],[NSString stringWithFormat:@"HDUMP_IMAGES=%@",json],[NSString stringWithFormat:@"HDUMP_TOKEN=%@",job[@"token"]]];
                pid_t pid=0;BOOL frontboard=[launcher isEqualToString:@"fbs"];int spawnCode=0;
                if(!frontboard){
                    spawnCode=HDSpawn(HDHostPath(job[@"executable"]),@[],env,YES,-1,&pid,&error);
                    if(!spawnCode)HDWait(pid,60,-1,nil,&error);
                    else launchUnavailable=spawnCode==202 || spawnCode==EPERM || spawnCode==EACCES || spawnCode==ENOEXEC || spawnCode==ENOTSUP;
                }
                if((frontboard || spawnCode) && !hdSignal && ![launcher isEqualToString:@"spawn"]){
                    NSString *bundleID=HDAppBundleIDForExecutable(job[@"executable"]);
                    if(bundleID){
                        launchUnavailable=NO;
                        if(!frontboard)fprintf(stderr,"hdump: falling back to FrontBoard launch\n");error=nil;
                        HDRunFrontBoardJob(bundleID,job,runtime,json,&error);
                    }else if(frontboard){launchUnavailable=YES;error=HDError(69,@"FrontBoard launch requires an application executable.");}
                }
            }
        }
        if(error){
            reply.code=error.code>0 && error.code<256?(int32_t)error.code:70;
            if(launchUnavailable && index<jobs.count && HDExecutableIsExtension(jobs[index][@"executable"]) && (reply.code==69 || reply.code==71))reply.flags=HDReplyExtensionUnavailable;
            NSData *message=[error.localizedDescription dataUsingEncoding:NSUTF8StringEncoding]?:[@"Injection failed." dataUsingEncoding:NSUTF8StringEncoding];
            const uint8_t *bytes=message.bytes;NSUInteger length=MIN(message.length,sizeof(reply.message)-1);
            // The fixed IPC record must end at a UTF-8 boundary. Cutting through
            // a Chinese character made the worker discard the entire diagnostic.
            if(length<message.length)while(length && (bytes[length]&0xc0)==0x80)length--;
            memcpy(reply.message,bytes,length);reply.message[length]=0;
        }
        if(!HDSocketTransfer(channel,&reply,sizeof reply,YES,1)){
            protocolFailed=YES;HDKill(worker);
            HDReapChild(worker,&status);break;
        }
    }}@catch(NSException *exception){
        // FrontBoard's own finally cleans injection state, but the output worker
        // still belongs to this supervisor and may be waiting for an IPC reply.
        HDKill(worker);HDReapChild(worker,&status);
        fprintf(stderr,"ERR Supervisor failed: %s\n",HDProtocolText(exception.reason?:@"Unexpected exception.").UTF8String);
        return 70;
    }@finally{close(channel);}
    // Cleanup can cross the metadata/finalization deadline after an explicit
    // stop request. Keep the observed signal's status instead of reclassifying
    // that cancellation as a timeout while waiting for the worker to terminate.
    if(hdSignal){fprintf(stderr,"ERR Export interrupted.\n");return 128+hdSignal;}
    if(timedOut){
        const char *phase=finalizing?"Export finalization":"Runtime image export";double limit=finalizing?300.0:workerTimeout;
        if(completionLate)fprintf(stderr,"ERR %s completion arrived after its %.0f-second deadline.\n",phase,limit);
        else fprintf(stderr,"ERR %s exceeded %.0f seconds; its worker was terminated.\n",phase,limit);
        return 124;
    }
    if(pollError){fprintf(stderr,"ERR Cannot monitor output worker IPC: %s.\n",strerror(pollError));return 71;}
    if(disconnectedStalled){fprintf(stderr,"ERR Output worker did not exit after closing its IPC channel.\n");return 71;}
    if(protocolFailed){fprintf(stderr,"ERR Worker IPC message was interrupted or incomplete.\n");return 71;}
    if(WIFEXITED(status) && WEXITSTATUS(status)==0 && !finalizing){fprintf(stderr,"ERR Output worker exited without finalizing its export.\n");return 71;}
    if(WIFSIGNALED(status))fprintf(stderr,"ERR Output worker terminated by signal %d.\n",WTERMSIG(status));
    return WIFEXITED(status)?WEXITSTATUS(status):(WIFSIGNALED(status)?128+WTERMSIG(status):70);
}
