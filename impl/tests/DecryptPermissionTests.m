#import <Foundation/Foundation.h>
#include <errno.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

// The exact production permission helper runs against host-only process/syscall
// boundaries. This fixture never forks, calls ptrace or maps encrypted pages.
typedef enum {
    AlreadyDebugged,CancelledInitially,StatusFailure,CancelStatus,ForkFailure,
    ChildSuccess,ChildDenied,ChildSignalled,MissingChild,StoppedChild,WaitError,
    WaitInterrupted,WaitingTimeout,WaitingCancel,CancelReap,LateReap,LateStatus,
    FinalStatusFailure,PermissionDenied
} Scenario;
static Scenario scenario;
static BOOL interrupted;
static double fixtureClock;
static NSUInteger failures,statusCalls,forkCalls,waitCalls,killCalls,sleepCalls;
static BOOL HDInterrupted(void){return interrupted;}
static BOOL Check(BOOL ok,NSString *message){
    if(!ok){fprintf(stderr,"FAIL scenario=%d %s\n",scenario,message.UTF8String);failures++;}
    return ok;
}
static int HDTestCSOps(pid_t pid,unsigned operation,void *output,size_t size){
    Check(pid==getpid() && operation==0 && size==sizeof(uint32_t),@"Query only this supervisor's code-signing status");
    statusCalls++;
    if((scenario==StatusFailure && statusCalls==1) || (scenario==FinalStatusFailure && statusCalls==2)){errno=EACCES;return -1;}
    if(scenario==CancelStatus && statusCalls==1)interrupted=YES;
    if(scenario==LateStatus && statusCalls==2)fixtureClock=13;
    *(uint32_t *)output=(scenario==AlreadyDebugged || scenario==CancelStatus || (statusCalls>1 && scenario!=PermissionDenied))?0x10000000:0;
    return 0;
}
static pid_t HDTestFork(void){
    forkCalls++;
    if(scenario==ForkFailure){errno=EAGAIN;return -1;}
    return 4242;
}
static int HDTestClockGettime(clockid_t clock,struct timespec *value){
    Check(clock==CLOCK_MONOTONIC,@"Permission setup uses a monotonic clock");
    value->tv_sec=(time_t)fixtureClock;value->tv_nsec=(long)((fixtureClock-value->tv_sec)*1e9);return 0;
}
static int HDTestNanosleep(const struct timespec *delay,struct timespec *remaining){
    (void)remaining;sleepCalls++;
    Check(delay->tv_sec==0 && delay->tv_nsec==10000000,@"Bounded waits yield between nonblocking probes");
    if(scenario==WaitingTimeout)fixtureClock=12;
    if(scenario==WaitingCancel)interrupted=YES;
    return 0;
}
static int HDTestKill(pid_t pid,int signal){
    killCalls++;
    Check(pid==4242 && signal==SIGKILL,@"Cleanup targets only the private permission child");
    return 0;
}
static pid_t HDTestWaitPID(pid_t pid,int *status,int options){
    waitCalls++;
    Check(pid==4242,@"Wait only for this permission child");
    if(killCalls){
        Check(options==0,@"Killed child is reaped before returning");
        if(killCalls==1 && waitCalls==2){errno=EINTR;return -1;}
        *status=SIGKILL;return pid;
    }
    Check(options==WNOHANG,@"Live permission wait must not block cancellation/deadline checks");
    if(scenario==WaitingTimeout || scenario==WaitingCancel)return 0;
    if(scenario==MissingChild){errno=ECHILD;return -1;}
    if(scenario==WaitError){errno=EINVAL;return -1;}
    if(scenario==WaitInterrupted && waitCalls==1){errno=EINTR;return -1;}
    if(scenario==CancelReap)interrupted=YES;
    if(scenario==LateReap)fixtureClock=12;
    *status=scenario==ChildDenied?(1<<8):scenario==ChildSignalled?SIGTERM:scenario==StoppedChild?((SIGSTOP<<8)|0x7f):0;
    return pid;
}
#define csops HDTestCSOps
#define fork HDTestFork
#define waitpid HDTestWaitPID
#define kill HDTestKill
#define clock_gettime HDTestClockGettime
#define nanosleep HDTestNanosleep
#include "HDDecryptPermission.inc"
#undef csops
#undef fork
#undef waitpid
#undef kill
#undef clock_gettime
#undef nanosleep

int main(void){
    @autoreleasepool {
        // Raw statuses supplied by the host boundary must represent the Darwin
        // wait states that exercise the production WIF* decisions.
        int hdExit0=0,hdExit1=1<<8,hdSignal=SIGTERM,hdStop=(SIGSTOP<<8)|0x7f;
        Check(WIFEXITED(hdExit0) && WIFEXITED(hdExit1) && WIFSIGNALED(hdSignal) && WIFSTOPPED(hdStop),@"Host wait status fixtures represent exit, signal and stop");
        for(scenario=AlreadyDebugged;scenario<=PermissionDenied;scenario++){
            fixtureClock=10;interrupted=scenario==CancelledInitially;
            statusCalls=forkCalls=waitCalls=killCalls=sleepCalls=0;errno=0;
            BOOL ok=HDDecryptAllowExecutablePages();int failure=errno;
            BOOL success=scenario==AlreadyDebugged || scenario==ChildSuccess || scenario==WaitInterrupted;
            Check(ok==success,@"Accept only a timely completed child plus actual CS_DEBUGGED, or the existing flag");
            int expected=(scenario==CancelledInitially || scenario==CancelStatus || scenario==WaitingCancel || scenario==CancelReap)?ECANCELED:
                (scenario==StatusFailure || scenario==FinalStatusFailure)?EACCES:scenario==ForkFailure?EAGAIN:
                scenario==MissingChild?ECHILD:scenario==StoppedChild?EIO:scenario==WaitError?EINVAL:
                (scenario==WaitingTimeout || scenario==LateReap || scenario==LateStatus)?ETIMEDOUT:EPERM;
            if(!ok)Check(failure==expected,@"Preserve cancellation, timeout, syscall failure or denied permission errno");
            BOOL noChild=scenario==AlreadyDebugged || scenario==CancelledInitially || scenario==StatusFailure || scenario==CancelStatus || scenario==ForkFailure;
            Check(forkCalls==(noChild && scenario!=ForkFailure?0:1),@"Cancellation/already-debugged/status failure do not fork; fork failure is not retried");
            if(noChild)Check(waitCalls==0 && killCalls==0,@"No child identity means no wait or signal");
            BOOL cleanup=scenario==StoppedChild || scenario==WaitError || scenario==WaitingTimeout || scenario==WaitingCancel;
            Check(killCalls==(cleanup?1:0),@"Stopped, failed or interrupted live children are killed once; reaped identities are never signalled");
            if(cleanup)Check(waitCalls>=2,@"Failure cleanup consumes the killed child's final wait status");
            if(scenario==WaitingTimeout || scenario==WaitingCancel)Check(sleepCalls==1,@"Timeout/cancel stop the bounded wait on its next probe");
        }
        if(!failures)puts("Decrypt permission: 19 process-boundary scenarios passed (no ptrace/fork/mmap)");
        return failures?1:0;
    }
}
