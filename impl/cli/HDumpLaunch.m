#import "HDumpLaunch.h"
#import "HDumpFiles.h"
#import <objc/runtime.h>
#import <objc/message.h>
#include <dlfcn.h>
#include <errno.h>
#include <glob.h>
#include <mach/mach.h>
#include <signal.h>
#include <time.h>

static void HDSleepMS(long ms){struct timespec t={.tv_sec=ms/1000,.tv_nsec=(ms%1000)*1000000L};nanosleep(&t,NULL);}

NSString *HDAppBundleIDForExecutable(NSString *executable) {
    NSString *bundle=[HDHostPath(executable) stringByDeletingLastPathComponent];
    if(![bundle.pathExtension.lowercaseString isEqualToString:@"app"])return nil; // FrontBoard cannot launch an appex.
    NSDictionary *info=[NSDictionary dictionaryWithContentsOfFile:[bundle stringByAppendingPathComponent:@"Info.plist"]];
    id identifier=info[@"CFBundleIdentifier"];
    return [identifier isKindOfClass:NSString.class]&&[identifier length]?identifier:nil;
}

NSString *HDAppDataContainer(NSString *bundleID) {
    glob_t g={0};NSString *found=nil;
    NSString *pattern=HDHostPath(@"/var/mobile/Containers/Data/Application/*/.com.apple.mobile_container_manager.metadata.plist");
    if(glob(pattern.fileSystemRepresentation,0,NULL,&g)==0){
        for(size_t i=0;i<g.gl_pathc && !found;i++){
            NSDictionary *meta=[NSDictionary dictionaryWithContentsOfFile:@(g.gl_pathv[i])];
            if([meta[@"MCMMetadataIdentifier"] isEqual:bundleID])found=HDRealPath([@(g.gl_pathv[i]) stringByDeletingLastPathComponent]);
        }
    }
    globfree(&g);return found;
}

static NSString *HDFBSKey(void *lib,const char *symbol,NSString *fallback) {
    void *p=lib?dlsym(lib,symbol):NULL;
    if(p){NSString *__unsafe_unretained value=*(NSString *__unsafe_unretained *)p;if([value isKindOfClass:NSString.class])return value;}
    return fallback;
}

static pid_t HDFBSPid(id service,NSString *bundleID) {
    SEL sel=sel_registerName("pidForApplication:");
    if(![service respondsToSelector:sel])return 0;
    return ((pid_t(*)(id,SEL,id))objc_msgSend)(service,sel,bundleID);
}

BOOL HDLaunchAppViaFBS(NSString *bundleID,NSDictionary<NSString *,NSString *> *environment,pid_t *pid,NSError **error) {
    *pid=0;
    void *lib=dlopen("/System/Library/PrivateFrameworks/FrontBoardServices.framework/FrontBoardServices",RTLD_NOW);
    Class cls=objc_getClass("FBSSystemService");
    SEL shared=sel_registerName("sharedService"),open=sel_registerName("openApplication:options:clientPort:withResult:"),port=sel_registerName("createClientPort");
    if(!cls || ![cls respondsToSelector:shared]){if(error)*error=HDError(69,@"FrontBoardServices is unavailable.");return NO;}
    id service=((id(*)(id,SEL))objc_msgSend)(cls,shared);
    if(!service || ![service respondsToSelector:open] || ![service respondsToSelector:port]){if(error)*error=HDError(69,@"FBSSystemService does not support openApplication.");return NO;}
    // A fresh process is needed for the runtime constructor and tweak-loader filter.
    pid_t old=HDFBSPid(service,bundleID);
    if(old>0){kill(old,SIGKILL);for(int i=0;i<60 && kill(old,0)==0;i++)HDSleepMS(50);}
    NSMutableDictionary *options=[@{
        HDFBSKey(lib,"FBSOpenApplicationOptionKeyUnlockDevice",@"__UnlockDevice"):@YES,
    } mutableCopy];
    if(environment.count)options[HDFBSKey(lib,"FBSOpenApplicationOptionKeyDebuggingOptions",@"__DebugOptions")]=@{
        HDFBSKey(lib,"FBSDebugOptionKeyEnvironment",@"__Environment"):environment,
        HDFBSKey(lib,"FBSDebugOptionKeyArguments",@"__Arguments"):@[],
    };
    mach_port_t client=((mach_port_t(*)(id,SEL))objc_msgSend)(service,port);
    dispatch_semaphore_t done=dispatch_semaphore_create(0);__block NSError *launchError=nil;
    void (^result)(NSError *)=^(NSError *e){launchError=e;dispatch_semaphore_signal(done);};
    ((void(*)(id,SEL,id,id,mach_port_t,id))objc_msgSend)(service,open,bundleID,options,client,result);
    long timedOut=dispatch_semaphore_wait(done,dispatch_time(DISPATCH_TIME_NOW,(int64_t)20*NSEC_PER_SEC));
    if(client!=MACH_PORT_NULL)mach_port_deallocate(mach_task_self(),client);
    if(timedOut){if(error)*error=HDError(124,@"FrontBoard did not answer the launch request.");return NO;}
    if(launchError){if(error)*error=HDError(71,[NSString stringWithFormat:@"FrontBoard launch failed: %@",launchError.localizedDescription?:launchError.description]);return NO;}
    // The injected constructor may finish and _exit before we look; a missing pid is not an error,
    // the caller waits on the completion marker in the app's data container.
    for(int i=0;i<40;i++){pid_t p=HDFBSPid(service,bundleID);if(p>0){*pid=p;break;}HDSleepMS(50);}
    return YES;
}
