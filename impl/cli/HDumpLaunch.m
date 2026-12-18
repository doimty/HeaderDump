#import "HDumpLaunch.h"
#import "HDumpFiles.h"
#import "HDumpProcess.h"
#import "HDumpDeadlines.h"
#import <dispatch/dispatch.h>
#import <objc/runtime.h>
#import <objc/message.h>
#include <dlfcn.h>
#include <errno.h>
#include <glob.h>
#include <mach/mach.h>
#include <signal.h>
#include <time.h>

static void HDSleepMS(long ms){struct timespec t={.tv_sec=ms/1000,.tv_nsec=(ms%1000)*1000000L};nanosleep(&t,NULL);}
static double HDFBSClock(void){struct timespec t;clock_gettime(CLOCK_MONOTONIC,&t);return (double)t.tv_sec+(double)t.tv_nsec/1e9;}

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

static BOOL HDLaunchAppViaFBSInternal(NSString *bundleID,NSDictionary<NSString *,NSString *> *environment,BOOL activateSuspended,NSTimeInterval submissionBudget,NSTimeInterval pidBudget,BOOL requirePID,pid_t *pid,NSError **error) {
    *pid=0;
    if(HDInterrupted()){if(error)*error=HDError(HDInterruptionStatus(),@"Export interrupted before FrontBoard launch.");return NO;}
    void *lib=dlopen("/System/Library/PrivateFrameworks/FrontBoardServices.framework/FrontBoardServices",RTLD_NOW);
    Class cls=objc_getClass("FBSSystemService");
    SEL shared=sel_registerName("sharedService"),open=sel_registerName("openApplication:options:clientPort:withResult:"),port=sel_registerName("createClientPort");
    SEL openNoPort=sel_registerName("openApplication:options:withResult:");
    if(!cls || ![cls respondsToSelector:shared]){if(error)*error=HDError(69,@"FrontBoardServices is unavailable.");return NO;}
    id service=((id(*)(id,SEL))objc_msgSend)(cls,shared);
    BOOL portAPI=service && [service respondsToSelector:open] && [service respondsToSelector:port];
    BOOL noPortAPI=service && [service respondsToSelector:openNoPort];
    if(!portAPI && !noPortAPI){if(error)*error=HDError(69,@"FBSSystemService does not support openApplication.");return NO;}
    // A fresh process is needed for the runtime constructor and tweak-loader filter.
    pid_t old=HDFBSPid(service,bundleID);
    // The service lookup can outlast a cancellation request. Check it before
    // terminating an existing app on behalf of an export that has been stopped.
    if(HDInterrupted()){if(error)*error=HDError(HDInterruptionStatus(),@"Export interrupted before terminating the previous application process.");return NO;}
    if(old>0){
        if(kill(old,SIGKILL)!=0 && errno!=ESRCH){if(error)*error=HDError(71,@"Cannot terminate the previous application process.");return NO;}
        for(int i=0;i<60 && kill(old,0)==0 && !HDInterrupted();i++)HDSleepMS(50);
        if(HDInterrupted()){if(error)*error=HDError(HDInterruptionStatus(),@"Export interrupted while waiting for the previous application process.");return NO;}
        if(kill(old,0)==0 || errno!=ESRCH){if(error)*error=HDError(71,@"The previous application process did not exit; refusing to reuse it.");return NO;}
    }
    NSMutableDictionary *options=[NSMutableDictionary dictionary];
    NSString *suspendedKey=HDFBSKey(lib,"FBSOpenApplicationOptionKeyActivateSuspended",@"__ActivateSuspended");
    NSString *unlockKey=HDFBSKey(lib,"FBSOpenApplicationOptionKeyUnlockDevice",@"__UnlockDevice");
    if(activateSuspended)options[suspendedKey]=@YES;
    if(!activateSuspended || requirePID)options[unlockKey]=@YES;
    if(environment.count)options[HDFBSKey(lib,"FBSOpenApplicationOptionKeyDebuggingOptions",@"__DebugOptions")]=@{
        HDFBSKey(lib,"FBSDebugOptionKeyEnvironment",@"__Environment"):environment,
        HDFBSKey(lib,"FBSDebugOptionKeyArguments",@"__Arguments"):@[],
    };
    // On device (RootHide, root from a terminal) createClientPort returns
    // MACH_PORT_NULL; the port-less openApplication:options:withResult: works there.
    mach_port_t client=portAPI?((mach_port_t(*)(id,SEL))objc_msgSend)(service,port):MACH_PORT_NULL;
    dispatch_semaphore_t done=dispatch_semaphore_create(0);NSLock *completionLock=[NSLock new];
    BOOL submitted=NO;
    __block NSError *launchError=nil;
    void (^result)(NSError *)=^(NSError *e){
        [completionLock lock];launchError=e;[completionLock unlock];
        // A late reply must not kill a newer process after the caller releases its
        // FrontBoard lock. The caller owns cleanup of the PID observed before return.
        dispatch_semaphore_signal(done);
    };
    @try{
        // Creating a client port (or selecting the port-less fallback) may take
        // time. A stop request received there must not start a fresh app.
        if(HDInterrupted()){if(error)*error=HDError(HDInterruptionStatus(),@"Export interrupted before submitting the FrontBoard launch request.");return NO;}
        if(client==MACH_PORT_NULL && !noPortAPI){if(error)*error=HDError(71,@"Cannot create a FrontBoard launch client port.");return NO;}
        double deadline=HDFBSClock()+submissionBudget;
        for(;;){
        if(HDInterrupted() || HDFBSClock()>=deadline){if(error)*error=HDError(HDInterrupted()?HDInterruptionStatus():124,HDInterrupted()?@"Export interrupted during FrontBoard launch.":@"FrontBoard did not answer the launch request.");return NO;}
        submitted=YES;
        if(client!=MACH_PORT_NULL)((void(*)(id,SEL,id,id,mach_port_t,id))objc_msgSend)(service,open,bundleID,options,client,result);
        else ((void(*)(id,SEL,id,id,id))objc_msgSend)(service,openNoPort,bundleID,options,result);
        BOOL answered=NO;
        while(!HDInterrupted() && HDFBSClock()<deadline){
            if(dispatch_semaphore_wait(done,dispatch_time(DISPATCH_TIME_NOW,NSEC_PER_SEC/10))==0){answered=YES;break;}
        }
        [completionLock lock];NSError *replyError=launchError;[completionLock unlock];
        // Submission itself and a successful semaphore wait can consume the
        // remaining response budget. A late callback cannot grant a new window.
        if(!answered || HDInterrupted() || HDFBSClock()>=deadline){
            if(error)*error=HDError(HDInterrupted()?HDInterruptionStatus():124,HDInterrupted()?@"Export interrupted during FrontBoard launch.":@"FrontBoard did not answer the launch request.");return NO;
        }
        if(replyError){
            if(activateSuspended && !requirePID){activateSuspended=NO;[options removeObjectForKey:suspendedKey];options[unlockKey]=@YES;continue;}
            if(error)*error=HDError(71,[NSString stringWithFormat:@"FrontBoard launch failed: %@",replyError.localizedDescription?:replyError.description]);return NO;
        }
        break;
        }
        // Runtime injection may exit before lookup; FairPlay requires a live
        // suspended process and therefore treats a missing PID as a failure.
        double pidDeadline=HDFBSClock()+pidBudget;
        while(!HDInterrupted() && HDFBSClock()<pidDeadline){pid_t p=HDFBSPid(service,bundleID);if(p>0 && p!=old){*pid=p;break;}HDSleepMS(50);}
        if(HDInterrupted()){
            if(error)*error=HDError(HDInterruptionStatus(),@"Export interrupted while locating the FrontBoard application process.");return NO;
        }
        if(requirePID && *pid<=0){if(error)*error=HDError(124,@"FrontBoard did not provide the suspended application PID.");return NO;}
        return YES;
    }@finally{
        // Error replies and exceptions can arrive after the service has started
        // a process. Hand the currently observed new PID to the caller's cleanup
        // before its FrontBoard lock is released; late callbacks never kill a PID.
        @try{if(submitted && *pid<=0){pid_t current=HDFBSPid(service,bundleID);if(current>0 && current!=old)*pid=current;}}
        @finally{if(client!=MACH_PORT_NULL)mach_port_deallocate(mach_task_self(),client);}
    }
}

BOOL HDLaunchAppViaFBS(NSString *bundleID,NSDictionary<NSString *,NSString *> *environment,pid_t *pid,NSError **error) {
    return HDLaunchAppViaFBSInternal(bundleID,environment,YES,HD_FRONTBOARD_SUBMISSION_BUDGET_SECONDS,2.0,NO,pid,error);
}

BOOL HDLaunchApplicationSuspended(NSString *bundleID,pid_t *pid,NSError **error) {
    return HDLaunchAppViaFBSInternal(bundleID,nil,YES,15.0,15.0,YES,pid,error);
}
