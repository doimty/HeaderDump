#undef recv
#undef send
#undef poll
#undef read
#undef posix_spawn
#undef kill
#undef clock_gettime
#undef waitpid
#import <Foundation/Foundation.h>
#import "HDumpProcess.h"
#import "HDumpFiles.h"
#import "HDumpLaunch.h"
#include <CommonCrypto/CommonDigest.h>
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

// No device launch is possible in this host fixture. The empty/pending plans below
// exercise only the real supervisor, socket protocol, wait and process-group cleanup.
NSString *HDAppBundleIDForExecutable(NSString *path){(void)path;return nil;}
NSString *HDAppDataContainer(NSString *bundleID){(void)bundleID;return nil;}
BOOL HDLaunchAppViaFBS(NSString *bundleID,NSDictionary *environment,pid_t *pid,NSError **error){
    (void)bundleID;(void)environment;*pid=0;if(error)*error=HDError(69,@"Host fixture cannot launch an iOS app.");return NO;
}
typedef struct {uint32_t index;unsigned char digest[32];} Request;
typedef struct {int32_t code;uint32_t flags;char message[1024];} Reply;
typedef enum {Valid,Missing,Duplicate,BadDigest,Premature,Truncated,Timeout,EOFBeforeExit,ErrorBeforeExit,ClosedWithoutExit,PollInterrupted,PollFailure} Scenario;
static NSUInteger failures;
static void Check(BOOL ok,NSString *message){if(!ok){fprintf(stderr,"FAIL %s\n",message.UTF8String);failures++;}}
static _Atomic long injectionClockOffset;
static BOOL transferClockControlled,transferWriting;
static double transferClock,transferReturnedAt;
static int transferDescriptor=-1;
static NSUInteger transferCalls;
int HDTestClockGettime(clockid_t clock,struct timespec *time){
    int result=clock_gettime(clock,time);
    if(result==0 && clock==CLOCK_MONOTONIC){
        if(transferClockControlled){time->tv_sec=(time_t)transferClock;time->tv_nsec=(long)((transferClock-time->tv_sec)*1e9);}
        else time->tv_sec+=atomic_load(&injectionClockOffset);
    }
    return result;
}
static BOOL frontBoardAlive;
static int frontBoardProbeError;
static NSUInteger frontBoardProbes;
static double frontBoardClock,frontBoardProbeClock;
static BOOL frontBoardInterrupted;
static double HDCompletionClock(void){return frontBoardClock;}
static BOOL HDCompletionInterrupted(void){return frontBoardInterrupted;}
static int HDCompletionProbe(pid_t pid,int signal){
    Check(pid==4242 && signal==0,@"Completion readiness only probes the observed PID; no process is signalled");frontBoardProbes++;
    if(frontBoardProbeClock)frontBoardClock=frontBoardProbeClock;
    if(frontBoardAlive)return 0;
    errno=frontBoardProbeError;return -1;
}
// The exact production decision is compiled here as well as in HDumpProcess.m.
// Only process liveness is controlled; times are explicit deterministic inputs.
#define kill HDCompletionProbe
#define HDClock HDCompletionClock
#define HDInterrupted HDCompletionInterrupted
#include "HDFrontBoardCompletion.inc"
#undef HDInterrupted
#undef HDClock
#undef kill
static void FrontBoardCompletion(void){
    pid_t pid=4242;BOOL exited=NO;double settled=0;frontBoardProbes=0;frontBoardAlive=YES;frontBoardProbeError=ESRCH;
    Check(!HDFrontBoardOutputSettled(&pid,YES,100,&settled,&exited) && settled==0 && pid==4242 && !exited,@"A done marker cannot release a known-live target while its finalizer is still running");
    Check(!HDFrontBoardOutputSettled(&pid,YES,102,&settled,&exited) && settled==0,@"Marker age cannot replace observed process exit");
    frontBoardAlive=NO;frontBoardProbeError=EPERM;
    Check(!HDFrontBoardOutputSettled(&pid,YES,103,&settled,&exited) && settled==0 && pid==4242 && !exited,@"An inaccessible process is not presumed to have exited");
    frontBoardProbeError=ESRCH;
    Check(!HDFrontBoardOutputSettled(&pid,YES,104,&settled,&exited) && settled==104 && pid==0 && exited,@"The first confirmed exit releases the old PID before starting the one-second collection grace");
    Check(frontBoardProbes==4,@"Only the target's live/inaccessible/first-exit observations probe its PID");
    // The numeric PID could now belong to another process. An authoritative
    // exit must survive both its reuse and an absent/provisional marker.
    frontBoardAlive=YES;
    Check(!HDFrontBoardOutputSettled(&pid,NO,104.999,&settled,&exited) && settled==104,@"A confirmed exit keeps its original grace without requiring a marker or probing a reused identity");
    Check(HDFrontBoardOutputSettled(&pid,NO,105,&settled,&exited),@"An exited target without a marker reaches worker validation after the full grace");
    Check(frontBoardProbes==4 && pid==0,@"Grace completion never probes or restores the released PID");
    NSUInteger probes=frontBoardProbes;settled=0;exited=NO;
    Check(!HDFrontBoardOutputSettled(&pid,NO,120,&settled,&exited) && settled==0,@"An unavailable PID without a marker cannot complete");
    Check(!HDFrontBoardOutputSettled(&pid,YES,121,&settled,&exited) && settled==121 && !exited,@"An unavailable PID uses a bounded marker grace without inventing an observed exit");
    Check(!HDFrontBoardOutputSettled(&pid,NO,121.5,&settled,&exited) && settled==0,@"A withdrawn marker resets the unavailable-PID grace");
    Check(!HDFrontBoardOutputSettled(&pid,YES,122,&settled,&exited) && !HDFrontBoardOutputSettled(&pid,YES,122.999,&settled,&exited) && HDFrontBoardOutputSettled(&pid,YES,123,&settled,&exited),@"A replacement marker needs its own complete grace before collection");
    Check(frontBoardProbes==probes,@"Missing-PID fallback never sends a process-group probe to PID zero");
}
static void FrontBoardWaitDeadline(void){
    frontBoardAlive=NO;frontBoardProbeError=ESRCH;
    for(unsigned hasPID=0;hasPID<2;hasPID++)for(unsigned boundary=0;boundary<3;boundary++){
        pid_t pid=hasPID?4242:0;BOOL exited=NO;double settled=158;
        if(hasPID)Check(!HDFrontBoardOutputSettled(&pid,YES,158,&settled,&exited) && pid==0 && exited,@"Observe a real exit before testing its elapsed grace and deadline");
        frontBoardClock=boundary==0?159.999:boundary==1?160:161;
        frontBoardProbeClock=0;frontBoardInterrupted=NO;
        int state=HDFrontBoardWaitStep(&pid,YES,160,&settled,&exited);
        Check(state==(boundary==0?1:-1) && pid==0 && exited==(BOOL)hasPID,@"Only a timely exit/marker grace permits collection; actual exit and no-PID fallback stay distinct");
    }
    // A PID probe can itself consume the remaining time. Check the production
    // clock again after the real readiness decision, and drop the exited PID.
    for(unsigned cancelled=0;cancelled<2;cancelled++){
        pid_t pid=4242;BOOL exited=NO;double settled=0;
        frontBoardClock=159;frontBoardProbeClock=cancelled?159.5:160;frontBoardInterrupted=cancelled;
        Check(HDFrontBoardWaitStep(&pid,YES,160,&settled,&exited)==-1 && pid==0 && exited,@"A slow exit probe or simultaneous cancellation rejects completion without retaining a stale PID");
    }
    frontBoardProbeClock=0;frontBoardInterrupted=NO;frontBoardClock=159;
    pid_t pid=4242;BOOL exited=NO;double settled=0;
    Check(HDFrontBoardWaitStep(&pid,NO,160,&settled,&exited)==0 && pid==0 && exited && settled==159,@"Even an incomplete first exit grace immediately relinquishes the PID used by caller cleanup");
    NSUInteger probes=frontBoardProbes;frontBoardAlive=YES;frontBoardClock=159.25;frontBoardInterrupted=YES;
    Check(HDFrontBoardWaitStep(&pid,NO,160,&settled,&exited)==-1 && pid==0 && exited && settled==159,@"Cancellation during exit grace cannot restore a stale PID for termination");
    frontBoardInterrupted=NO;frontBoardClock=160;
    Check(HDFrontBoardWaitStep(&pid,NO,160,&settled,&exited)==-1 && pid==0 && exited && frontBoardProbes==probes,@"A deadline during exit grace rejects collection without probing or retaining the exited identity");
    pid=4242;exited=NO;settled=158;
    Check(HDFrontBoardWaitStep(&pid,YES,160,&settled,&exited)==-1 && pid==4242 && !exited && settled==0,@"Expiry keeps a known-live target available for the caller's existing termination path");
    frontBoardAlive=NO;
}
static const char *const cancelledSpawnPath="/fixture/HeaderDumpCancelled.app/HeaderDumpCancelled";
static pid_t cancelledSpawnPID;
static NSUInteger cancelledSpawnCalls,cancelledSpawnResumes;
static NSString *extensionRefusalPath;
static NSUInteger extensionRefusalCalls;
static unsigned helperDeadlinePhase;
static pid_t helperDeadlinePID;
static BOOL helperDeadlineReaped;
static int helperDeadlineStatus,helperDeadlineReadFD=-1;
static NSUInteger helperDeadlineLateSignals;
static unsigned supervisorDeadlinePhase;
static pid_t supervisorDeadlinePID;
static BOOL supervisorDeadlineReaped;
static int supervisorDeadlineStatus;
static NSUInteger supervisorDeadlineLateSignals;
// Report an intermediate traced-stop status without tracing or consuming the
// actual host child. Subsequent calls still reach the real waitpid and reap it.
static unsigned stoppedWaitPhase;
static pid_t stoppedWaitPID;
static BOOL stoppedWaitReported,stoppedReapReported,stoppedWaitReaped;
static int stoppedWaitStatus,stoppedWaitReadFD=-1;
static NSUInteger stoppedWaitLateSignals;
int HDTestKill(pid_t pid,int signal){
    if(pid==cancelledSpawnPID && signal==SIGCONT)cancelledSpawnResumes++;
    if(helperDeadlinePhase && helperDeadlineReaped && (pid==helperDeadlinePID || pid==-helperDeadlinePID))helperDeadlineLateSignals++;
    if(supervisorDeadlinePhase && supervisorDeadlineReaped && (pid==supervisorDeadlinePID || pid==-supervisorDeadlinePID))supervisorDeadlineLateSignals++;
    if(stoppedWaitPhase && stoppedWaitReaped && (pid==stoppedWaitPID || pid==-stoppedWaitPID))stoppedWaitLateSignals++;
    return kill(pid,signal);
}
pid_t HDTestWaitPID(pid_t pid,int *status,int options){
    if(stoppedWaitPhase && pid==stoppedWaitPID){
        if(options==WNOHANG && !stoppedWaitReported){
            stoppedWaitReported=YES;*status=(SIGSTOP<<8)|0x7f;
            if(stoppedWaitPhase==2)atomic_store(&injectionClockOffset,101);
            return pid;
        }
        if(options==0 && !stoppedReapReported && (stoppedWaitPhase==2 || stoppedWaitPhase==4 || stoppedWaitPhase==5)){
            stoppedReapReported=YES;*status=(SIGSTOP<<8)|0x7f;return pid;
        }
    }
    pid_t result=waitpid(pid,status,options);
    if(stoppedWaitPhase && pid==stoppedWaitPID && result==pid && (WIFEXITED(*status) || WIFSIGNALED(*status))){stoppedWaitReaped=YES;stoppedWaitStatus=*status;}
    if(helperDeadlinePhase && pid==helperDeadlinePID && result==pid){
        helperDeadlineReaped=YES;helperDeadlineStatus=*status;
        if(helperDeadlinePhase!=2)atomic_store(&injectionClockOffset,101);
        if(helperDeadlinePhase==3)Check(raise(SIGINT)==0,@"Deliver cancellation as the real helper is reaped");
    }
    if(supervisorDeadlinePhase && pid==supervisorDeadlinePID && result==pid && (WIFEXITED(*status) || WIFSIGNALED(*status))){
        supervisorDeadlineReaped=YES;supervisorDeadlineStatus=*status;
        atomic_store(&injectionClockOffset,601);
        if(supervisorDeadlinePhase==4)Check(raise(SIGTERM)==0,@"Deliver cancellation as the real output worker is reaped");
    }
    return result;
}
#define waitpid HDTestWaitPID
#define hd_wait HDAppWait
#include "HDAppWait.inc"
#undef hd_wait
#undef waitpid
int HDTestPosixSpawn(pid_t *pid,const char *path,const posix_spawn_file_actions_t *actions,
                     const posix_spawnattr_t *attributes,char *const argv[],char *const environment[]){
    if(extensionRefusalPath && strcmp(path,extensionRefusalPath.fileSystemRepresentation)==0){
        extensionRefusalCalls++;*pid=0;return ENOTSUP;
    }
    if(strcmp(path,cancelledSpawnPath)!=0){
        int result=posix_spawn(pid,path,actions,attributes,argv,environment);
        if(result==0 && helperDeadlinePhase)helperDeadlinePID=*pid;
        if(result==0 && stoppedWaitPhase && stoppedWaitPhase<=2)stoppedWaitPID=*pid;
        return result;
    }
    cancelledSpawnCalls++;
    // Only this fake app path uses a stopped C/POSIX child. There is no iOS
    // program or target initializer here, even with the regressed resume path.
    pid_t child=fork();if(child<0)return errno;
    if(child==0){if(setpgid(0,0)!=0)_exit(93);raise(SIGSTOP);_exit(0);}
    int status=0;pid_t waited;
    do{waited=waitpid(child,&status,WUNTRACED);}while(waited<0 && errno==EINTR);
    if(waited!=child || !WIFSTOPPED(status)){
        kill(child,SIGKILL);while(waitpid(child,NULL,0)<0 && errno==EINTR){}return EIO;
    }
    cancelledSpawnPID=child;*pid=child;
    if(raise(SIGTERM)==0)return 0;
    int saved=errno;kill(child,SIGKILL);while(waitpid(child,NULL,0)<0 && errno==EINTR){}*pid=0;return saved?:EIO;
}
// Only the Mac compile redirects production recv to this boundary. A real
// dispatch source/socket still drives cancellation; other supervisor reads pass
// through unchanged. Transient faults happen once; reset persists until exit.
static _Atomic int receiveFault,receiveCalls,receiveDescriptor=-1;
static int lateReplyDescriptor=-1;
static int injectionReplyDescriptor=-1;
static void DelayFinalizationReply(void){
    struct timespec remaining={.tv_sec=2,.tv_nsec=100000000};
    while(nanosleep(&remaining,&remaining)!=0 && errno==EINTR){}
}
ssize_t HDTestSend(int fd,const void *bytes,size_t length,int flags){
    ssize_t result=send(fd,bytes,length,flags);
    if(transferClockControlled && transferWriting && fd==transferDescriptor && length==sizeof(Request) && result==(ssize_t)length){transferCalls++;transferClock=transferReturnedAt;}
    return result;
}
ssize_t HDTestRecv(int fd,void *bytes,size_t length,int flags){
    atomic_store(&receiveDescriptor,fd);
    atomic_fetch_add(&receiveCalls,1);int code=atomic_load(&receiveFault);
    if(code){
        if(code==EINTR || code==EAGAIN)atomic_store(&receiveFault,0);
        errno=code;return -1;
    }
    if(fd==lateReplyDescriptor && length==sizeof(Reply) && flags==MSG_DONTWAIT){
        lateReplyDescriptor=-1;DelayFinalizationReply();
    }
    if(fd==injectionReplyDescriptor && length==sizeof(Reply) && flags==MSG_DONTWAIT){
        injectionReplyDescriptor=-1;atomic_store(&injectionClockOffset,101);
    }
    ssize_t result=recv(fd,bytes,length,flags);
    if(transferClockControlled && !transferWriting && fd==transferDescriptor && length==sizeof(Reply) && result==(ssize_t)length){transferCalls++;transferClock=transferReturnedAt;}
    return result;
}
static int pollFault,pollDescriptor=-1,pollCalls;
static void (^pollStep)(void);
int HDTestPoll(struct pollfd *descriptors,nfds_t count,int timeout){
    if(pollDescriptor>=0 && count==1 && descriptors[0].fd==pollDescriptor){
        pollCalls++;
        if(pollFault){int code=pollFault;if(code==EINTR)pollFault=0;errno=code;return -1;}
        if(pollStep)pollStep();
    }
    return poll(descriptors,count,timeout);
}
static BOOL trackDiagnosticReads,diagnosticReadStarted;
static size_t injectionProgressLength;
static int diagnosticReadFault,diagnosticReadCalls,diagnosticReadDescriptor=-1;
static pid_t diagnosticReadPID;
static char diagnosticReadPrefix[128];static size_t diagnosticReadPrefixLength;
ssize_t HDTestRead(int fd,void *bytes,size_t length){
    if(stoppedWaitPhase && stoppedWaitPhase<=2 && length==4096)stoppedWaitReadFD=fd;
    if(helperDeadlinePhase && length==4096){
        helperDeadlineReadFD=fd;
        if(helperDeadlinePhase==2 && helperDeadlineReaped)atomic_store(&injectionClockOffset,101);
    }
    if(injectionProgressLength && length==injectionProgressLength){
        injectionProgressLength=0;atomic_store(&injectionClockOffset,101);
    }
    // Only HDDrainDiagnostics requests 4096-byte reads during these serial
    // helper scenarios. All other production reads pass through unchanged.
    if(!trackDiagnosticReads || length!=4096)return read(fd,bytes,length);
    diagnosticReadCalls++;diagnosticReadDescriptor=fd;
    int fault=diagnosticReadFault;
    if(fault==EINTR || fault==EAGAIN || (fault==EIO && diagnosticReadStarted)){
        if(fault!=EIO)diagnosticReadFault=0;
        errno=fault;return -1;
    }
    ssize_t count=read(fd,bytes,length);
    if(count>0 && fault==EIO){
        size_t size=MIN((size_t)count,sizeof(diagnosticReadPrefix)-1-diagnosticReadPrefixLength);
        memcpy(diagnosticReadPrefix+diagnosticReadPrefixLength,bytes,size);diagnosticReadPrefixLength+=size;diagnosticReadPrefix[diagnosticReadPrefixLength]=0;
        // A pipe may split the PID line. Wait for its newline before injecting
        // the permanent fault so child-reaping assertions use the complete PID.
        if(strchr(diagnosticReadPrefix,'\n')){
            diagnosticReadStarted=YES;
            int pid=0;if(sscanf(diagnosticReadPrefix,"HDREAD %d",&pid)==1 && pid>0)diagnosticReadPID=(pid_t)pid;
        }
    }
    return count;
}
static BOOL Transfer(int fd,void *bytes,size_t length,BOOL writing){
    uint8_t *cursor=bytes;
    while(length){ssize_t count=writing?write(fd,cursor,length):read(fd,cursor,length);if(count<0 && errno==EINTR)continue;if(count<=0)return NO;cursor+=count;length-=(size_t)count;}
    return YES;
}
static int CancelSuspendedSpawn(void){
    HDInstallSignalHandlers();
    NSDictionary *job=@{@"executable":@(cancelledSpawnPath),@"requests":@[],@"session":@"/unused",@"token":@"fixture"};
    NSData *json=[NSJSONSerialization dataWithJSONObject:job options:NSJSONWritingSortedKeys error:nil];
    Request request={.index=0};CC_SHA256(json.bytes,(CC_LONG)json.length,request.digest);
    int channel[2];if(socketpair(AF_UNIX,SOCK_STREAM,0,channel)!=0)return 91;
    fflush(NULL);pid_t worker=fork();
    if(worker==0){
        close(channel[0]);if(setpgid(0,0)!=0)_exit(93);
        Reply reply={0};
        BOOL transferred=Transfer(channel[1],&request,sizeof(request),YES) && Transfer(channel[1],&reply,sizeof(reply),NO);
        close(channel[1]);_exit(transferred?reply.code:91);
    }
    close(channel[1]);if(worker<0){close(channel[0]);return 92;}
    int result=HDSupervise(worker,channel[0],@[job],@"/unused-runtime",@"spawn",5);
    Check(result==143 && HDInterruptionStatus()==143,@"Cancellation inside suspended spawn keeps SIGTERM status through supervisor cleanup");
    Check(cancelledSpawnCalls==1 && cancelledSpawnPID>0,@"Production spawn reaches the stopped host-child boundary exactly once");
    Check(cancelledSpawnResumes==0,@"A cancelled suspended injection child never receives SIGCONT");
    int status=0;errno=0;pid_t waited=cancelledSpawnPID>0?waitpid(cancelledSpawnPID,&status,WNOHANG):0;
    Check(waited<0 && errno==ECHILD,@"A cancelled suspended child is terminated and reaped before returning");
    if(cancelledSpawnPID>0 && waited==0){kill(cancelledSpawnPID,SIGKILL);while(waitpid(cancelledSpawnPID,NULL,0)<0 && errno==EINTR){}}
    errno=0;Check(waitpid(worker,&status,WNOHANG)<0 && errno==ECHILD,@"The supervisor also reaps its output worker after cancellation");
    errno=0;Check(fcntl(channel[0],F_GETFD)<0 && errno==EBADF,@"Suspended-spawn cancellation closes the supervisor IPC descriptor");
    fprintf(stderr,"Suspended-spawn cancellation: %s (%lu failures)\n",failures?"FAILED":"passed",(unsigned long)failures);
    return failures?1:0;
}
static int CancelAcrossDeadline(int cancellationSignal){
    HDInstallSignalHandlers();
    int channel[2];if(socketpair(AF_UNIX,SOCK_STREAM,0,channel)!=0)return 91;
    fflush(NULL);pid_t worker=fork();
    if(worker==0){
        // An uncooperative host worker forces cleanup across the short
        // metadata deadline. Only C/POSIX runs after fork; no target is launched.
        close(channel[0]);if(setpgid(0,0)!=0)_exit(93);
        if(signal(SIGTERM,SIG_IGN)==SIG_ERR)_exit(94);
        char ready=1;if(!Transfer(channel[1],&ready,1,YES))_exit(95);
        for(;;)pause();
    }
    close(channel[1]);if(worker<0){close(channel[0]);return 92;}
    char ready=0;
    Check(Transfer(channel[0],&ready,1,NO) && ready==1,@"Cancellation/deadline worker is ready and ignores SIGTERM");
    __block BOOL sent=NO;
    pollDescriptor=channel[0];pollFault=0;pollCalls=0;
    pollStep=^{if(!sent){sent=YES;Check(raise(cancellationSignal)==0,@"Deliver an explicit cancellation before the blocking supervisor poll");}};
    int result=HDSupervise(worker,channel[0],@[],@"",@"spawn",0.05);
    pollStep=nil;pollDescriptor=-1;pollFault=0;
    Check(sent && pollCalls>1 && result==128+cancellationSignal && HDInterruptionStatus()==128+cancellationSignal,@"Explicit cancellation retains 130/143 even when worker cleanup crosses the metadata deadline");
    int status=0;errno=0;
    Check(waitpid(worker,&status,WNOHANG)<0 && errno==ECHILD,@"Cancellation/deadline cleanup terminates and reaps the SIGTERM-ignoring worker");
    errno=0;Check(fcntl(channel[0],F_GETFD)<0 && errno==EBADF,@"Cancellation/deadline cleanup closes the supervisor channel");
    fprintf(stderr,"Cancellation across deadline (%d): %s (%lu failures)\n",cancellationSignal,failures?"FAILED":"passed",(unsigned long)failures);
    return failures?1:0;
}
static int CancellationChannel(const char *mode){
    int channel[2];
    if(socketpair(AF_UNIX,SOCK_STREAM,0,channel)!=0)return 91;
    if(dup2(channel[0],STDIN_FILENO)<0){close(channel[0]);close(channel[1]);return 92;}
    if(channel[0]!=STDIN_FILENO)close(channel[0]);
    if(strcmp(mode,"--cancel-eintr")==0)atomic_store(&receiveFault,EINTR);
    if(strcmp(mode,"--cancel-eagain")==0)atomic_store(&receiveFault,EAGAIN);
    if(strcmp(mode,"--cancel-reset")==0)atomic_store(&receiveFault,ECONNRESET);
    HDInstallSignalHandlers();NSError *error=nil;
    if(setenv("HDUMP_CANCEL_STDIN","1",1)!=0 || !HDMonitorCancellation(&error)){
        close(STDIN_FILENO);close(channel[1]);return 93;
    }
    // The monitor owns a duplicate. Retain the peer during the error cases so
    // an eventual EOF cannot make a regressed error-ignoring handler pass.
    close(STDIN_FILENO);
    if(strcmp(mode,"--cancel-eof")==0){close(channel[1]);channel[1]=-1;}
    else{char byte=1;Check(Transfer(channel[1],&byte,1,YES),@"Deliver UI cancellation readiness");}
    for(unsigned i=0;i<200 && !HDInterrupted();i++){
        struct timespec delay={.tv_nsec=10000000};nanosleep(&delay,NULL);
    }
    Check(HDInterrupted() && HDInterruptionStatus()==143,@"UI byte, EOF or permanent receive failure reaches SIGTERM cleanup");
    Check(atomic_load(&receiveCalls)>0,@"The production monitor uses the injected receive boundary");
    if(strcmp(mode,"--cancel-eintr")==0 || strcmp(mode,"--cancel-eagain")==0)
        Check(atomic_load(&receiveCalls)>=2,@"Transient receive failure retries without losing the stop request");
    int monitored=atomic_load(&receiveDescriptor);BOOL closed=NO;
    for(unsigned i=0;i<200 && monitored>=0;i++){
        errno=0;if(fcntl(monitored,F_GETFD)<0 && errno==EBADF){closed=YES;break;}
        struct timespec delay={.tv_nsec=10000000};nanosleep(&delay,NULL);
    }
    Check(closed,@"Cancelling the read source closes its duplicated socket descriptor");
    if(channel[1]>=0)close(channel[1]);
    fprintf(stderr,"Cancellation monitor %s: %s (%lu failures)\n",mode,failures?"FAILED":"passed",(unsigned long)failures);
    return failures?1:0;
}
@interface HDThrowingPlan : NSObject
- (NSUInteger)count;
@end
@implementation HDThrowingPlan
- (NSUInteger)count{@throw [NSException exceptionWithName:@"HDPlanFixture" reason:@"Fixture plan exception" userInfo:nil];}
@end
static int Transition(int fd,BOOL bad){
    Request request={.index=UINT32_MAX};Reply reply={0};if(bad)request.digest[0]=1;
    if(!Transfer(fd,&request,sizeof(request),YES) || !Transfer(fd,&reply,sizeof(reply),NO))return 91;
    if(reply.flags)return 92;return reply.code;
}
static void Run(Scenario scenario,int expected,NSString *name){
    int channel[2];
    if(socketpair(AF_UNIX,SOCK_STREAM,0,channel)!=0){failures++;return;}
    fflush(NULL);pid_t child=fork();
    if(child==0){
        // After fork, use only C/POSIX. Never enter Foundation's ObjC runtime here.
        close(channel[0]);if(setpgid(0,0)!=0)_exit(93);
        if(scenario==Missing)_exit(0);
        if(scenario==Timeout){for(;;)pause();}
        if(scenario==PollFailure){
            signal(SIGTERM,SIG_IGN);
            // Tell the parent that ignoring SIGTERM is active before injecting
            // the monitor fault. No Foundation calls occur after this fork.
            char ready=1;if(!Transfer(channel[1],&ready,1,YES))_exit(94);
            for(;;)pause();
        }
        if(scenario==ClosedWithoutExit){close(channel[1]);for(;;)pause();}
        if(scenario==ErrorBeforeExit){close(channel[1]);struct timespec delay={.tv_nsec=250000000};nanosleep(&delay,NULL);_exit(65);}
        if(scenario==Truncated){uint32_t partial=UINT32_MAX;Transfer(channel[1],&partial,sizeof(partial),YES);close(channel[1]);_exit(0);}
        int result=Transition(channel[1],scenario==BadDigest);
        if(scenario==Duplicate && !result)result=Transition(channel[1],NO);
        close(channel[1]);
        if(scenario==EOFBeforeExit){struct timespec delay={.tv_nsec=250000000};nanosleep(&delay,NULL);}
        _exit(result);
    }
    close(channel[1]);
    if(child<0){close(channel[0]);failures++;return;}
    if(scenario==PollFailure){char ready=0;Check(Transfer(channel[0],&ready,1,NO) && ready==1,@"Poll failure worker is ready and ignores SIGTERM");}
    BOOL polling=scenario==PollInterrupted || scenario==PollFailure;
    pollDescriptor=polling?channel[0]:-1;pollCalls=0;pollFault=scenario==PollInterrupted?EINTR:(scenario==PollFailure?ENOMEM:0);
    NSArray *jobs=scenario==Premature?@[@{@"executable":@"/unused/Fixture.app/Fixture"}]:@[];
    // The fallback deadline prevents the old busy-loop behavior from hanging CI.
    // A repaired monitor reports 71 before that deadline rather than 124 later.
    int result=HDSupervise(child,channel[0],jobs,@"",@"spawn",scenario==Timeout?0.1:(scenario==PollFailure?1:5));
    if(polling)Check(pollCalls>=(scenario==PollInterrupted?2:1),@"Production supervisor reaches the injected poll boundary and retries EINTR");
    pollDescriptor=-1;pollFault=0;
    if(result!=expected){fprintf(stderr,"FAIL %s: %d (expected %d)\n",name.UTF8String,result,expected);failures++;}
    if(scenario==PollFailure){
        int status=0;errno=0;Check(waitpid(child,&status,WNOHANG)<0 && errno==ECHILD,@"Monitor failure terminates and reaps the worker");
        errno=0;Check(fcntl(channel[0],F_GETFD)<0 && errno==EBADF,@"Monitor failure closes its IPC descriptor");
    }
}
static void LongErrorReply(void){
    // The prefix length makes the old 1023-byte truncation cut inside a Han
    // character. The nonexistent path cannot launch any host/device executable.
    NSString *path=[@"/missing/" stringByAppendingString:[@"汉" stringByPaddingToLength:700 withString:@"汉" startingAtIndex:0]];
    NSDictionary *job=@{@"executable":path,@"requests":@[],@"session":@"/unused",@"token":@"fixture"};
    NSData *json=[NSJSONSerialization dataWithJSONObject:job options:NSJSONWritingSortedKeys error:nil];
    Request request={.index=0};CC_SHA256(json.bytes,(CC_LONG)json.length,request.digest);
    int channel[2],capture[2];
    if(socketpair(AF_UNIX,SOCK_STREAM,0,channel)!=0){failures++;return;}
    if(pipe(capture)!=0){close(channel[0]);close(channel[1]);failures++;return;}
    fflush(NULL);pid_t child=fork();
    if(child==0){
        close(channel[0]);close(capture[0]);if(setpgid(0,0)!=0)_exit(93);
        Reply reply={0};
        BOOL received=Transfer(channel[1],&request,sizeof(request),YES) && Transfer(channel[1],&reply,sizeof(reply),NO);
        if(received)received=Transfer(capture[1],&reply,sizeof(reply),YES);
        close(capture[1]);close(channel[1]);_exit(received?reply.code:91);
    }
    close(channel[1]);close(capture[1]);
    if(child<0){close(channel[0]);close(capture[0]);failures++;return;}
    int status=HDSupervise(child,channel[0],@[job],@"/unused-runtime",@"spawn",5);
    Reply reply={0};BOOL received=Transfer(capture[0],&reply,sizeof(reply),NO);close(capture[0]);
    Check(received && status==71 && reply.code==71,@"Long spawn error is returned through production supervisor IPC");
    reply.message[sizeof(reply.message)-1]=0;
    NSString *message=[[NSString alloc] initWithBytes:reply.message length:strlen(reply.message) encoding:NSUTF8StringEncoding];
    Check(message!=nil && [message hasPrefix:@"Cannot spawn /missing/汉"] && message.length>100,@"Truncated Chinese diagnostic remains valid UTF-8 and retains its useful prefix");
}
static void WorkerReplyPolling(BOOL finalization,int fault){
    int channel[2];if(socketpair(AF_UNIX,SOCK_STREAM,0,channel)!=0){failures++;return;}
    Reply reply={0};
    Check(Transfer(channel[1],&reply,sizeof(reply),YES),@"Queue a real supervisor reply before exercising the worker's poll boundary");
    NSDictionary *job=@{@"executable":@"/unused/Fixture.app/Fixture",@"session":@"/unused/headerdump-poll-fixture",@"token":@"fixture",@"requests":@[],@"base":@0,@"total":@0};
    pollDescriptor=channel[0];pollFault=fault;pollCalls=0;NSError *error=nil;
    BOOL ok=finalization?HDRequestFinalization(channel[0],&error):HDRequestInjectedJob(channel[0],0,job,&error);
    int calls=pollCalls;pollDescriptor=-1;pollFault=0;
    if(fault==EINTR){
        Check(ok && !error && calls>=2,@"Worker response waits retry EINTR and consume the real queued reply");
    }else{
        NSString *prefix=finalization?@"Cannot wait for export finalization response: ":@"Cannot wait for injection response: ";
        Check(!ok && [error.domain isEqualToString:@"HeaderDump"] && error.code==71 && calls==1 && [error.localizedDescription hasPrefix:prefix] && [error.localizedDescription containsString:@(strerror(fault))],@"Permanent worker poll errors retain their system cause and exit code 71 instead of reporting a timeout");
    }
    Request request={0};ssize_t received;
    do{received=recv(channel[1],&request,sizeof(request),MSG_DONTWAIT);}while(received<0 && errno==EINTR);
    Check(received==(ssize_t)sizeof(request),@"Worker wait sends its complete request over the real socket without leaving the fixture blocked on a missing request");
    Check(request.index==(finalization?UINT32_MAX:0),@"Worker wait retains the correct finalization or injection request kind");
    Check(fcntl(channel[0],F_GETFD)>=0,@"Worker wait leaves its caller-owned channel open for cleanup");
    close(channel[0]);close(channel[1]);
}
static void ExtensionRefusalReply(NSString *path,BOOL extension){
    NSDictionary *job=@{@"executable":path,@"requests":@[],@"session":@"/unused",@"token":@"fixture"};
    NSData *json=[NSJSONSerialization dataWithJSONObject:job options:NSJSONWritingSortedKeys error:nil];
    Request request={.index=0};CC_SHA256(json.bytes,(CC_LONG)json.length,request.digest);
    int channel[2],capture[2];
    if(socketpair(AF_UNIX,SOCK_STREAM,0,channel)!=0){Check(NO,@"Create extension refusal IPC pair");return;}
    if(pipe(capture)!=0){close(channel[0]);close(channel[1]);Check(NO,@"Create extension reply capture");return;}
    fflush(NULL);pid_t child=fork();
    if(child==0){
        // A C/POSIX worker only exchanges bytes. The selected spawn boundary
        // refuses every attempt reaching spawn without launching a target.
        close(channel[0]);close(capture[0]);if(setpgid(0,0)!=0)_exit(93);
        Reply reply={0};BOOL received=Transfer(channel[1],&request,sizeof(request),YES) && Transfer(channel[1],&reply,sizeof(reply),NO);
        if(received)received=Transfer(capture[1],&reply,sizeof(reply),YES);
        close(capture[1]);close(channel[1]);_exit(received?reply.code:91);
    }
    close(channel[1]);close(capture[1]);
    if(child<0){close(channel[0]);close(capture[0]);Check(NO,@"Create extension refusal worker");return;}
    extensionRefusalPath=path;extensionRefusalCalls=0;int status;
    @try{status=HDSupervise(child,channel[0],@[job],@"/unused-runtime",@"spawn",5);}
    @finally{extensionRefusalPath=nil;}
    Reply reply={0};BOOL received=Transfer(capture[0],&reply,sizeof(reply),NO);close(capture[0]);
    // A Mac without the private persona functions may reject that setup before
    // the spawn boundary. The ordinary root attempt must still reach the seam.
    Check(received && status==71 && reply.code==71 && extensionRefusalCalls>=1 && extensionRefusalCalls<=2,@"A real supervisor IPC reply retains launch refusal after available persona/root attempts, without launching a target");
    Check(reply.flags==(extension?1u:0u) && HDExecutableIsExtension(path)==extension,@"Only an immediate case-insensitive appex bundle authorizes the extension-refusal flag, never an ancestor or similar suffix");
    if(!received)return;
    int reader[2];if(socketpair(AF_UNIX,SOCK_STREAM,0,reader)!=0){Check(NO,@"Create worker refusal reader socket");return;}
    Check(Transfer(reader[1],&reply,sizeof(reply),YES),@"Queue the supervisor's actual refusal bytes for the production worker reader");
    NSError *error=nil;BOOL launched=HDRequestInjectedJob(reader[0],0,job,&error);
    Check(!launched && error.code==71 && HDInjectionFailureMaySkipExtension(error)==extension,@"The production worker preserves the supervisor's extension classification and fatal app refusal");
    Request sent={0};ssize_t count=recv(reader[1],&sent,sizeof(sent),MSG_DONTWAIT);
    Check(count==(ssize_t)sizeof(sent) && sent.index==0,@"The worker reader still sends the real injection request");
    close(reader[0]);close(reader[1]);
}
static void WorkerTransferDeadline(BOOL finalization,BOOL writing,unsigned boundary){
    int channel[2];if(socketpair(AF_UNIX,SOCK_STREAM,0,channel)!=0){Check(NO,@"Create the real transfer-deadline socket pair");return;}
    Reply reply={0};Check(Transfer(channel[1],&reply,sizeof(reply),YES),@"Queue a complete real response before testing its individual transfer budget");
    NSDictionary *job=@{@"executable":@"/unused/Fixture.app/Fixture",@"session":@"/unused/headerdump-transfer-fixture",@"token":@"fixture",@"requests":@[],@"base":@0,@"total":@0};
    transferDescriptor=channel[0];transferWriting=writing;transferClock=10;
    transferReturnedAt=boundary==0?10.999:boundary==1?11:11.1;
    transferCalls=0;transferClockControlled=YES;
    NSError *error=nil;BOOL ok=NO;
    @try{ok=finalization?HDRequestFinalization(channel[0],&error):HDRequestInjectedJob(channel[0],0,job,&error);}
    @finally{transferClockControlled=NO;transferDescriptor=-1;}
    Check(transferCalls==1,@"Only the selected complete real send/recv advances the host monotonic clock");
    if(boundary==0)Check(ok && !error,@"A complete request or reply before its one-second transfer deadline remains valid");
    else{
        NSString *message=!writing?@"Root supervisor reply interrupted or incomplete.":finalization?@"Cannot request export finalization.":@"Root supervisor request interrupted or disconnected.";
        Check(!ok && [error.domain isEqualToString:@"HeaderDump"] && error.code==71 && [error.localizedDescription isEqualToString:message],@"Reaching/passing the individual transfer deadline cannot be accepted within a longer response budget");
    }
    Request request={0};ssize_t received=recv(channel[1],&request,sizeof(request),MSG_DONTWAIT);
    Check(received==(ssize_t)sizeof(request) && request.index==(finalization?UINT32_MAX:0),@"Even a late successful send delivered one complete request; failure never retries or duplicates it");
    if(writing && boundary){
        Reply pending={0};Check(recv(channel[0],&pending,sizeof(pending),MSG_DONTWAIT)==(ssize_t)sizeof(pending),@"An expired request transfer fails before consuming the already-queued reply");
    }
    Check(fcntl(channel[0],F_GETFD)>=0,@"Transfer deadline failure leaves the caller-owned channel open for cleanup");
    close(channel[0]);close(channel[1]);
}
static void WorkerFinalizationTimeout(unsigned delayPhase){
    int channel[2];if(socketpair(AF_UNIX,SOCK_STREAM,0,channel)!=0){failures++;return;}
    if(delayPhase){
        Reply reply={0};
        Check(Transfer(channel[1],&reply,sizeof(reply),YES),@"Queue a real finalization reply before delaying its poll delivery");
        if(delayPhase==1){
            pollDescriptor=channel[0];pollFault=0;pollCalls=0;
            // Model descheduling while poll is in progress. No clock/socket
            // result is forged: the real reply stays queued throughout.
            pollStep=^{DelayFinalizationReply();};
        }else lateReplyDescriptor=channel[0];
    }
    NSError *error=nil;BOOL ok=HDRequestFinalization(channel[0],&error);
    BOOL delayedRead=delayPhase==2 && lateReplyDescriptor<0;
    pollStep=nil;pollDescriptor=-1;pollFault=0;lateReplyDescriptor=-1;
    Check(!ok && [error.domain isEqualToString:@"HeaderDump"] && error.code==124 && [error.localizedDescription isEqualToString:@"Export finalization response timed out."],delayPhase?@"A finalization success reply delivered after its deadline remains timeout 124":@"A missing finalization reply returns timeout 124 instead of IPC error 71");
    Request request={0};ssize_t received=recv(channel[1],&request,sizeof(request),MSG_DONTWAIT);
    Check(received==(ssize_t)sizeof(request) && request.index==UINT32_MAX,@"Finalization timeout still sends the real transition request");
    Check(fcntl(channel[0],F_GETFD)>=0,@"Finalization timeout preserves the caller-owned channel for cleanup");
    if(delayPhase==1){
        Reply reply={0};ssize_t pending=recv(channel[0],&reply,sizeof(reply),MSG_DONTWAIT);
        Check(pollCalls==1 && pending==(ssize_t)sizeof(reply),@"The late queued reply is rejected before it can be consumed as successful finalization");
    }
    if(delayPhase==2)Check(delayedRead,@"The production reply-body read crosses the same finalization deadline");
    close(channel[0]);close(channel[1]);
}
static void WorkerInjectionTimeout(BOOL progressRead){
    NSString *session=[NSTemporaryDirectory() stringByAppendingPathComponent:[@"headerdump-injection-deadline-" stringByAppendingString:NSUUID.UUID.UUIDString]];
    NSFileManager *fm=NSFileManager.defaultManager;
    if(![fm createDirectoryAtPath:session withIntermediateDirectories:NO attributes:nil error:nil]){Check(NO,@"Create injection deadline fixture directory");return;}
    NSString *progressPath=[session stringByAppendingPathComponent:@"progress.json"];
    if(progressRead){
        Check(HDWriteJSON(@{@"done":@0,@"total":@1,@"item":@"期限样本"},progressPath,NULL),@"Write the real progress snapshot before its deadline");
        injectionProgressLength=[NSData dataWithContentsOfFile:progressPath].length;
        Check(injectionProgressLength>0,@"Arm the deadline seam for the exact real JSON read length");
    }
    int channel[2];if(socketpair(AF_UNIX,SOCK_STREAM,0,channel)!=0){Check(NO,@"Create injection deadline IPC pair");injectionProgressLength=0;[fm removeItemAtPath:session error:nil];return;}
    Reply reply={0};Check(Transfer(channel[1],&reply,sizeof(reply),YES),@"Queue the real injection reply before observing its delayed delivery");
    if(!progressRead)injectionReplyDescriptor=channel[0];
    NSDictionary *job=@{@"executable":@"/unused/Fixture.app/Fixture",@"session":session,@"token":@"fixture",@"requests":@[@{}],@"base":@0,@"total":@1};
    NSError *error=nil;BOOL ok=HDRequestInjectedJob(channel[0],0,job,&error);
    BOOL advanced=atomic_load(&injectionClockOffset)==101;
    atomic_store(&injectionClockOffset,0);injectionProgressLength=0;injectionReplyDescriptor=-1;
    Check(advanced && !ok && [error.domain isEqualToString:@"HeaderDump"] && error.code==124 && [error.localizedDescription isEqualToString:@"Injection response timed out."],progressRead?@"Reading progress past the injection deadline cannot accept the pending success reply":@"An injection reply-body read past the deadline cannot return success");
    Request request={0};ssize_t received=recv(channel[1],&request,sizeof(request),MSG_DONTWAIT);
    Check(received==(ssize_t)sizeof(request) && request.index==0,@"Injection deadline checks retain the real job request");
    if(progressRead){
        ssize_t pending=recv(channel[0],&reply,sizeof(reply),MSG_DONTWAIT);
        Check(pending==(ssize_t)sizeof(reply),@"Progress expiry is detected before consuming the queued success reply");
    }
    Check(fcntl(channel[0],F_GETFD)>=0,@"Injection deadline leaves the caller-owned IPC channel open");
    close(channel[0]);close(channel[1]);[fm removeItemAtPath:session error:nil];
}
static void WorkerProgressItems(NSUInteger total){
    NSString *session=[NSTemporaryDirectory() stringByAppendingPathComponent:[@"headerdump-progress-" stringByAppendingString:NSUUID.UUID.UUIDString]];
    NSFileManager *fm=NSFileManager.defaultManager;NSError *error=nil;
    if(![fm createDirectoryAtPath:session withIntermediateDirectories:NO attributes:nil error:&error]){Check(NO,error.localizedDescription?:@"Create progress fixture directory");return;}
    int channel[2];if(socketpair(AF_UNIX,SOCK_STREAM,0,channel)!=0){Check(NO,@"Create progress IPC pair");[fm removeItemAtPath:session error:nil];return;}
    FILE *status=HDStatusStream(),*capture=tmpfile();int saved=dup(fileno(status));
    if(!capture || saved<0){
        Check(NO,@"Preserve progress output stream");if(capture)fclose(capture);if(saved>=0)close(saved);
        close(channel[0]);close(channel[1]);[fm removeItemAtPath:session error:nil];return;
    }
    NSArray *records=total==1?@[
        @[@0.0,@1.0,@"第一张"],@[@YES,@1,@"布尔完成"],@[@1,@YES,@"布尔总数"],
        @[@0.5,@1,@"小数完成"],@[@1,@1.5,@"小数总数"],@[@(-1),@1,@"负数完成"],
        @[@2,@1,@"超额完成"],@[@1e100,@1,@"越界完成"],@[@1,@1e100,@"越界总数"],
        @[@1,@0,@"错误总数"],@[@"1",@1,@"字符串"],@[@1,@"1",@"字符串总数"],
        @[NSNull.null,@1,@"空值"],@[@1.0,@1.0,@"第一张"]
    ]:@[
        @[@0,@2,@"第一张"],@[@1,@2,@"第一张"],@[@YES,@2,@"布尔完成"],
        @[@1.5,@2,@"小数完成"],@[@1,@2.5,@"小数总数"],
        @[@1,@2,@"第二张"],@[@1,@2,@"第二张"],@[@2,@2,@"第二张"]
    ];
    __block NSUInteger step=0;int replyFD=channel[1];
    // Only poll readiness is stepped: each iteration reads a real atomically
    // written JSON file. The final iteration receives a real socket reply.
    pollDescriptor=channel[0];pollFault=0;pollCalls=0;
    pollStep=^{
        if(step>=records.count)return;
        NSArray *record=records[step++];NSError *failure=nil;
        Check(HDWriteJSON(@{@"done":record[0],@"total":record[1],@"item":record[2]},[session stringByAppendingPathComponent:@"progress.json"],&failure),@"Publish the next real injected progress record");
        if(step==records.count){Reply reply={0};Check(Transfer(replyFD,&reply,sizeof(reply),YES),@"Deliver the final supervisor reply");}
    };
    BOOL redirected=NO,ok=NO;
    @try{
        fflush(status);redirected=dup2(fileno(capture),fileno(status))>=0;
        Check(redirected,@"Capture the production PROGRESS stream");
        if(redirected){
            NSArray *requests=total==1?@[@{}]:@[@{},@{}];
            NSDictionary *job=@{@"executable":@"/unused/Fixture.app/Fixture",@"session":session,@"token":@"fixture",@"requests":requests,@"base":@3,@"total":@(total+3)};
            ok=HDRequestInjectedJob(channel[0],0,job,&error);fflush(status);
        }
    }@finally{
        pollStep=nil;pollDescriptor=-1;pollFault=0;
        if(redirected){fflush(status);Check(dup2(saved,fileno(status))>=0,@"Restore progress output stream");}
        close(saved);
    }
    rewind(capture);char bytes[1024];size_t length=fread(bytes,1,sizeof(bytes),capture);fclose(capture);
    NSString *output=[[NSString alloc] initWithBytes:bytes length:length encoding:NSUTF8StringEncoding];
    Check(ok && !error && step==records.count,@"Production worker consumes each progress snapshot before completion");
    NSString *expected=total==1?@"PROGRESS 3/4 第一张\nPROGRESS 4/4 第一张\n":@"PROGRESS 3/5 第一张\nPROGRESS 4/5 第一张\nPROGRESS 4/5 第二张\nPROGRESS 5/5 第二张\n";
    Check([output isEqualToString:expected],@"Progress accepts exact non-boolean integer counts, ignores malformed snapshots, forwards changed image names and suppresses identical records");
    Request request={0};ssize_t received=recv(channel[1],&request,sizeof(request),MSG_DONTWAIT);
    Check(received==(ssize_t)sizeof(request) && request.index==0,@"Progress polling retains the real injected-job request");
    close(channel[0]);close(channel[1]);[fm removeItemAtPath:session error:nil];
}
static void ExceptionCleanup(void){
    int channel[2];if(socketpair(AF_UNIX,SOCK_STREAM,0,channel)!=0){failures++;return;}
    id plan=[HDThrowingPlan new];
    fflush(NULL);pid_t child=fork();
    if(child==0){
        close(channel[0]);if(setpgid(0,0)!=0)_exit(93);
        _exit(Transition(channel[1],NO));
    }
    close(channel[1]);if(child<0){close(channel[0]);failures++;return;}
    BOOL caught=NO;int result=-1;
    @try{result=HDSupervise(child,channel[0],plan,@"",@"spawn",5);}
    @catch(NSException *exception){
        (void)exception;caught=YES;
        // Keep a regression from leaving its child behind in the CI host.
        kill(-child,SIGKILL);kill(child,SIGKILL);
        while(waitpid(child,NULL,0)<0 && errno==EINTR){}
        close(channel[0]);
    }
    Check(!caught && result==70,@"Supervisor converts Foundation exceptions to an explicit failure");
    int status=0;errno=0;pid_t waited=waitpid(child,&status,WNOHANG);
    Check(waited<0 && errno==ECHILD,@"Exception cleanup reaps the output worker");
    Check(fcntl(channel[0],F_GETFD)<0 && errno==EBADF,@"Exception cleanup closes the IPC descriptor");
}
static void DiagnosticReadFailure(int fault){
    diagnosticReadFault=fault;diagnosticReadCalls=0;diagnosticReadDescriptor=-1;diagnosticReadPID=0;diagnosticReadPrefixLength=0;diagnosticReadStarted=NO;trackDiagnosticReads=YES;
    NSString *script=fault==EIO?@"trap '' TERM; printf 'HDREAD %s\\n' \"$$\" >&2; while :; do :; done":@"printf 'diagnostic fixture\\n' >&2; exit 0";
    NSError *error=nil;int code=HDRunTool(@"/bin/sh",@[@"-c",script],@[@"PATH=/usr/bin:/bin"],2,&error);
    trackDiagnosticReads=NO;diagnosticReadFault=0;
    if(fault==EIO){
        Check(diagnosticReadStarted && diagnosticReadCalls>=2 && code==74 && [error.domain isEqualToString:@"HeaderDump"] && error.code==74 && [error.localizedDescription containsString:@"Cannot read child diagnostics:"] && [error.localizedDescription containsString:@(strerror(EIO))] && [error.localizedDescription containsString:@"HDREAD "],@"Permanent diagnostic read failure terminates the helper and retains its errno and captured prefix");
        int status=0;errno=0;
        Check(diagnosticReadPID>0 && waitpid(diagnosticReadPID,&status,WNOHANG)<0 && errno==ECHILD,@"Diagnostic failure reaps the real helper before returning");
    }else Check(code==0 && !error && diagnosticReadCalls>=2,@"Interrupted or temporarily unavailable diagnostics remain retryable and permit a real successful helper");
    errno=0;Check(diagnosticReadDescriptor>=0 && fcntl(diagnosticReadDescriptor,F_GETFD)<0 && errno==EBADF,@"Helper diagnostic channel is closed after success or read failure");
}
static void BeginStoppedWait(unsigned phase,pid_t pid){
    stoppedWaitPhase=phase;stoppedWaitPID=pid;stoppedWaitReported=stoppedReapReported=stoppedWaitReaped=NO;
    stoppedWaitStatus=0;stoppedWaitReadFD=-1;stoppedWaitLateSignals=0;atomic_store(&injectionClockOffset,0);
}
static void CheckStoppedWaitReaped(void){
    int status=0;errno=0;pid_t result=stoppedWaitPID>0?waitpid(stoppedWaitPID,&status,WNOHANG):0;
    Check(stoppedWaitPID>0 && result<0 && errno==ECHILD,@"The production wait has already reaped the real child after ignoring its intermediate status");
    // A regression must not leave a live CI fixture behind.
    if(stoppedWaitPID>0 && result==0){kill(-stoppedWaitPID,SIGKILL);kill(stoppedWaitPID,SIGKILL);while(waitpid(stoppedWaitPID,NULL,0)<0 && errno==EINTR){}}
}
static void HelperStoppedWait(BOOL timedOut){
    BeginStoppedWait(timedOut?2:1,0);
    NSError *error=nil;NSString *script=timedOut?@"while :; do :; done":@"exit 0";
    int code=HDRunTool(@"/bin/sh",@[@"-c",script],@[@"PATH=/usr/bin:/bin"],5,&error);
    stoppedWaitPhase=0;atomic_store(&injectionClockOffset,0);
    Check(stoppedWaitReported && stoppedWaitReaped && (timedOut?WIFSIGNALED(stoppedWaitStatus):(WIFEXITED(stoppedWaitStatus) && WEXITSTATUS(stoppedWaitStatus)==0)),@"Helper completion requires the real terminal wait status after a simulated traced stop");
    Check(timedOut?(code==124 && error.code==124 && stoppedReapReported):(code==0 && !error && !stoppedReapReported),@"An intermediate helper stop preserves normal success or timeout cleanup, including another stop during blocking reap");
    Check(stoppedWaitLateSignals==0,@"Intermediate helper statuses never cause signals after real termination has been reaped");
    errno=0;Check(stoppedWaitReadFD>=0 && fcntl(stoppedWaitReadFD,F_GETFD)<0 && errno==EBADF,@"Helper status handling still closes its diagnostic descriptor");
    CheckStoppedWaitReaped();
}
static void SupervisorStoppedWait(BOOL monitorFailure){
    int channel[2];if(socketpair(AF_UNIX,SOCK_STREAM,0,channel)!=0){Check(NO,@"Create stopped-status worker socket");return;}
    fflush(NULL);pid_t child=fork();
    if(child==0){
        close(channel[0]);if(setpgid(0,0)!=0)_exit(93);
        char ready=1;if(!Transfer(channel[1],&ready,1,YES))_exit(94);
        if(monitorFailure)for(;;)pause();
        int result=Transition(channel[1],NO);close(channel[1]);_exit(result);
    }
    close(channel[1]);if(child<0){close(channel[0]);Check(NO,@"Create the real host worker");return;}
    char ready=0;Check(Transfer(channel[0],&ready,1,NO) && ready==1,@"The host worker has its own process group before production supervision");
    BeginStoppedWait(monitorFailure?4:3,child);
    pollDescriptor=monitorFailure?channel[0]:-1;pollFault=monitorFailure?ENOMEM:0;pollCalls=0;
    int result=HDSupervise(child,channel[0],@[],@"",@"spawn",5);
    stoppedWaitPhase=0;pollDescriptor=-1;pollFault=0;
    Check(stoppedWaitReported && stoppedWaitReaped && (monitorFailure?WIFSIGNALED(stoppedWaitStatus):(WIFEXITED(stoppedWaitStatus) && WEXITSTATUS(stoppedWaitStatus)==0)),@"Supervisor completion requires the real worker's termination after a simulated traced stop");
    Check(result==(monitorFailure?71:0) && stoppedReapReported==monitorFailure,@"An intermediate worker stop preserves real finalization or monitor-error cleanup through another stop during blocking reap");
    Check(stoppedWaitLateSignals==0,@"Supervisor never signals a worker after real terminal reaping");
    errno=0;Check(fcntl(channel[0],F_GETFD)<0 && errno==EBADF,@"Intermediate worker status handling still closes IPC");
    CheckStoppedWaitReaped();
}
static void AppStoppedWait(int expected){
    fflush(NULL);pid_t child=fork();
    if(child==0){if(expected>=128){raise(expected-128);_exit(94);}_exit(expected);}
    if(child<0){Check(NO,@"Create a real app-bridge wait child");return;}
    BeginStoppedWait(5,child);
    int result=HDAppWait(child);stoppedWaitPhase=0;
    Check(stoppedReapReported && stoppedWaitReaped && !stoppedWaitReported && result==expected,@"The exact production app wait ignores an intermediate stop and preserves real success/error/signal status");
    CheckStoppedWaitReaped();
}
static void HelperCompletionDeadline(unsigned phase){
    helperDeadlinePhase=phase;helperDeadlinePID=0;helperDeadlineReaped=NO;helperDeadlineStatus=0;helperDeadlineReadFD=-1;helperDeadlineLateSignals=0;
    atomic_store(&injectionClockOffset,0);
    NSError *error=nil;int code=HDRunTool(@"/bin/sh",@[@"-c",@"exit 0"],@[@"PATH=/usr/bin:/bin"],5,&error);
    BOOL advanced=atomic_load(&injectionClockOffset)==101;
    helperDeadlinePhase=0;atomic_store(&injectionClockOffset,0);
    Check(advanced && helperDeadlineReaped && WIFEXITED(helperDeadlineStatus) && WEXITSTATUS(helperDeadlineStatus)==0,@"Late-result fixture reaps a real successful host shell and advances only the monotonic-clock boundary");
    NSInteger expected=phase==3?130:124;
    NSString *message=phase==3?@"Export interrupted.":@"Child completion arrived after its deadline.";
    Check(code==expected && [error.domain isEqualToString:@"HeaderDump"] && error.code==expected && [error.localizedDescription isEqualToString:message],@"A reaped or final-drain result past the helper deadline cannot return success, and cancellation keeps its signal status");
    Check(helperDeadlineLateSignals==0,@"Late completion never signals a reaped PID or its old process group");
    int status=0;errno=0;
    Check(helperDeadlinePID>0 && waitpid(helperDeadlinePID,&status,WNOHANG)<0 && errno==ECHILD,@"The late successful helper is already reaped when its timeout is returned");
    errno=0;Check(helperDeadlineReadFD>=0 && fcntl(helperDeadlineReadFD,F_GETFD)<0 && errno==EBADF,@"Late completion closes its private diagnostic descriptor");
}
static void SupervisorCompletionDeadline(unsigned phase){
    int channel[2];
    if(socketpair(AF_UNIX,SOCK_STREAM,0,channel)!=0){Check(NO,@"Create supervisor completion IPC pair");return;}
    fflush(NULL);pid_t child=fork();
    if(child==0){
        // A real C/POSIX worker performs the ordinary finalization handshake;
        // no iOS app, metadata, ptrace or Foundation runs after fork.
        close(channel[0]);if(setpgid(0,0)!=0)_exit(93);
        int result=phase==1?0:Transition(channel[1],NO);
        close(channel[1]);_exit(result?result:(phase==3?65:0));
    }
    close(channel[1]);
    if(child<0){close(channel[0]);Check(NO,@"Fork the host completion worker");return;}
    supervisorDeadlinePhase=phase;supervisorDeadlinePID=child;supervisorDeadlineReaped=NO;supervisorDeadlineStatus=0;supervisorDeadlineLateSignals=0;
    atomic_store(&injectionClockOffset,0);
    FILE *capture=tmpfile();int saved=dup(STDERR_FILENO);BOOL redirected=capture && saved>=0 && dup2(fileno(capture),STDERR_FILENO)>=0;
    Check(redirected,@"Capture the actual supervisor timeout diagnostic");
    int result=HDSupervise(child,channel[0],@[],@"",@"spawn",5);
    BOOL advanced=atomic_load(&injectionClockOffset)==601;
    supervisorDeadlinePhase=0;atomic_store(&injectionClockOffset,0);
    fflush(stderr);if(redirected)Check(dup2(saved,STDERR_FILENO)>=0,@"Restore supervisor diagnostics after deadline fixture");
    if(saved>=0)close(saved);
    NSString *output=nil;
    if(capture){rewind(capture);char bytes[1024];size_t count=fread(bytes,1,sizeof(bytes),capture);output=[[NSString alloc] initWithBytes:bytes length:count encoding:NSUTF8StringEncoding];fclose(capture);}
    int expected=phase==4?143:124;
    Check(advanced && supervisorDeadlineReaped && WIFEXITED(supervisorDeadlineStatus) && WEXITSTATUS(supervisorDeadlineStatus)==(phase==3?65:0),@"Production supervisor reaps a real completed worker before only its host clock advances");
    Check(result==expected,@"A late metadata/finalization result is 124; observed cancellation retains 143");
    NSString *message=phase==4?@"ERR Export interrupted.\n":phase==1?@"ERR Runtime image export completion arrived after its 5-second deadline.\n":@"ERR Export finalization completion arrived after its 300-second deadline.\n";
    Check([output isEqualToString:message],@"Late result diagnostic names the actual phase/budget without claiming an already-exited worker was killed");
    Check(supervisorDeadlineLateSignals==0,@"Late completion never signals a reaped worker or its old process group");
    int status=0;errno=0;Check(waitpid(child,&status,WNOHANG)<0 && errno==ECHILD,@"Completed worker is already reaped");
    errno=0;Check(fcntl(channel[0],F_GETFD)<0 && errno==EBADF,@"Late worker completion closes the supervisor IPC descriptor");
}
int main(int argc,const char *argv[]){
    @autoreleasepool {
        if(argc==2 && strcmp(argv[1],"--supervisor-completion-cancel")==0){HDInstallSignalHandlers();SupervisorCompletionDeadline(4);return failures?1:0;}
        if(argc==2 && strcmp(argv[1],"--helper-completion-cancel")==0){HDInstallSignalHandlers();HelperCompletionDeadline(3);return failures?1:0;}
        if(argc==2 && strcmp(argv[1],"--cancel-deadline-int")==0)return CancelAcrossDeadline(SIGINT);
        if(argc==2 && strcmp(argv[1],"--cancel-deadline-term")==0)return CancelAcrossDeadline(SIGTERM);
        if(argc==2 && strcmp(argv[1],"--cancel-suspended-spawn")==0)return CancelSuspendedSpawn();
        if(argc==2 && (strcmp(argv[1],"--cancel-byte")==0 || strcmp(argv[1],"--cancel-eof")==0 || strcmp(argv[1],"--cancel-eintr")==0 || strcmp(argv[1],"--cancel-eagain")==0 || strcmp(argv[1],"--cancel-reset")==0))return CancellationChannel(argv[1]);
        if(argc!=1)return 64;
        Check(signal(SIGCHLD,SIG_IGN)!=SIG_ERR,@"Simulate inherited automatic child reaping");
        HDInstallSignalHandlers();
        struct sigaction childDisposition={0};
        Check(sigaction(SIGCHLD,NULL,&childDisposition)==0 && childDisposition.sa_handler==SIG_DFL && !(childDisposition.sa_flags&SA_NOCLDWAIT),@"Cleanup setup restores waitable children after inherited SIGCHLD ignore");
        FrontBoardCompletion();
        FrontBoardWaitDeadline();
        Run(Valid,0,@"Finalize then exit");Run(Missing,71,@"Zero exit without finalization");
        Run(Duplicate,77,@"Repeated finalization");Run(BadDigest,77,@"Nonzero finalization digest");
        Run(Premature,77,@"Pending injection jobs");Run(Truncated,71,@"Truncated request");
        Run(EOFBeforeExit,0,@"Finalized worker closes IPC before returning");
        Run(ErrorBeforeExit,65,@"Worker failure survives a clean IPC close");
        Run(ClosedWithoutExit,71,@"Disconnected worker cannot wait forever");
        Run(Timeout,124,@"Metadata watchdog terminates worker");
        Run(PollInterrupted,0,@"Interrupted poll retries and finalizes normally");
        Run(PollFailure,71,@"Permanent poll failure cannot spin on a SIGTERM-ignoring worker");
        for(unsigned finalization=0;finalization<2;finalization++){
            WorkerReplyPolling(finalization,EINTR);
            WorkerReplyPolling(finalization,ENOMEM);
            for(unsigned writing=0;writing<2;writing++)for(unsigned boundary=0;boundary<3;boundary++)WorkerTransferDeadline(finalization,writing,boundary);
        }
        WorkerFinalizationTimeout(0);WorkerFinalizationTimeout(1);WorkerFinalizationTimeout(2);
        WorkerInjectionTimeout(YES);WorkerInjectionTimeout(NO);
        WorkerProgressItems(1);WorkerProgressItems(2);
        LongErrorReply();
        for(NSArray *entry in @[
            @[@"/fixture/App.app/PlugIns/Widget.appex/Widget",@YES],
            @[@"/fixture/App.app/PlugIns/Widget.APPEX/Widget",@YES],
            @[@"/fixture/App.app/PlugIns/Widget.ApPeX/Widget",@YES],
            @[@"/fixture/Outer.appex/Inner.app/Inner",@NO],
            @[@"/fixture/Widget.appex-backup/Widget",@NO],
            @[@"/fixture/Ordinary.app/Ordinary",@NO]
        ])ExtensionRefusalReply(entry[0],[entry[1] boolValue]);
        ExceptionCleanup();
        Check(WIFSTOPPED((SIGSTOP<<8)|0x7f) && !WIFEXITED((SIGSTOP<<8)|0x7f) && !WIFSIGNALED((SIGSTOP<<8)|0x7f),@"The host status boundary represents a stop rather than process termination");
        HelperStoppedWait(NO);HelperStoppedWait(YES);
        SupervisorStoppedWait(NO);SupervisorStoppedWait(YES);
        AppStoppedWait(0);AppStoppedWait(65);AppStoppedWait(128+SIGKILL);
        DiagnosticReadFailure(EINTR);DiagnosticReadFailure(EAGAIN);DiagnosticReadFailure(EIO);
        HelperCompletionDeadline(1);HelperCompletionDeadline(2);
        SupervisorCompletionDeadline(1);SupervisorCompletionDeadline(2);SupervisorCompletionDeadline(3);
        NSError *error=nil;
        NSArray *environment=@[@"PATH=/usr/bin:/bin",@"LC_ALL=C"];
        int code=HDRunTool(@"/bin/sh",@[@"-c",@"printf '\\033[31mparse failed\\033[0m\\nERR forged\\n' >&2; exit 65"],environment,5,&error);
        Check(code==65 && error.code==65 && [error.localizedDescription containsString:@"parse failed ERR forged"],@"Helper failure retains stderr as diagnostic text");
        Check([error.localizedDescription rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location==NSNotFound,@"Helper stderr cannot inject terminal or protocol control characters");
        error=nil;
        code=HDRunTool(@"/bin/sh",@[@"-c",@"i=0; while [ $i -lt 8192 ]; do printf '0123456789abcdef0123456789abcdef\\n' >&2; i=$((i+1)); done; exit 65"],environment,5,&error);
        Check(code==65 && error.localizedDescription.length<=4200 && [error.localizedDescription containsString:@"0123456789abcdef"],@"Drain stderr beyond its retained bound without deadlocking");
        NSString *chinese=[@"汉" stringByPaddingToLength:11000 withString:@"汉" startingAtIndex:0];
        NSString *script=[NSString stringWithFormat:@"printf '%%s' '%@' >&2; exit 65",chinese];error=nil;
        code=HDRunTool(@"/bin/sh",@[@"-c",script],environment,5,&error);
        Check(code==65 && error.code==65 && [error.localizedDescription containsString:@"汉汉汉"] && error.localizedDescription.length<=4200,@"Chinese helper diagnostics retain UTF-8 when the 32 KiB prefix cuts through a character");
        error=nil;
        code=HDRunTool(@"/bin/sh",@[@"-c",@"printf 'ERR ignored on success\\n' >&2; exit 0"],environment,5,&error);
        Check(code==0 && error==nil,@"Successful helper diagnostics cannot forge a failure");
        error=nil;
        code=HDRunTool(@"/bin/sh",@[@"-c",@"while :; do printf 'still running\\n' >&2; done"],environment,0.1,&error);
        Check(code==124 && error.code==124,@"Noisy helper still observes its deadline");
        fflush(NULL);pid_t signalled=fork();
        if(signalled==0){
            // Only C/POSIX after fork. Keep this signal state out of later cases.
            HDInstallSignalHandlers();
            _exit(raise(SIGINT)==0 && HDInterrupted() && HDInterruptionStatus()==130?0:1);
        }
        int signalStatus=0;pid_t waited=-1;
        if(signalled>0){do{waited=waitpid(signalled,&signalStatus,0);}while(waited<0 && errno==EINTR);}
        Check(signalled>0 && waited==signalled && WIFEXITED(signalStatus) && WEXITSTATUS(signalStatus)==0,@"SIGINT cancellation preserves exit status 130 instead of SIGTERM's 143");
        sigset_t blocked,original,current;sigemptyset(&blocked);sigaddset(&blocked,SIGINT);sigaddset(&blocked,SIGTERM);
        Check(sigprocmask(SIG_BLOCK,&blocked,&original)==0,@"Simulate inherited blocked cancellation signals");
        HDInstallSignalHandlers();
        Check(sigprocmask(SIG_BLOCK,NULL,&current)==0 && sigismember(&current,SIGINT)==0 && sigismember(&current,SIGTERM)==0,@"Installing cleanup handlers unblocks inherited cancellation signals");
        Check(raise(SIGTERM)==0 && HDInterrupted() && HDInterruptionStatus()==143,@"Unblocked SIGTERM reaches the production cancellation handler with status 143");
        NSString *marker=[NSTemporaryDirectory() stringByAppendingPathComponent:[@"headerdump-cancelled-helper-" stringByAppendingString:NSUUID.UUID.UUIDString]];error=nil;
        code=HDRunTool(@"/bin/sh",@[@"-c",@"printf unexpected > \"$1\"",@"fixture",marker],environment,5,&error);
        Check(code==143 && error.code==143 && [error.localizedDescription containsString:@"before helper launch"],@"A pending cancellation keeps its signal status before helper launch");
        Check(![NSFileManager.defaultManager fileExistsAtPath:marker],@"A previously cancelled job never launches the helper");
        [NSFileManager.defaultManager removeItemAtPath:marker error:nil];
        sigprocmask(SIG_SETMASK,&original,NULL);
        fprintf(stderr,"Supervisor: %s (%lu failures)\n",failures?"FAILED":"passed",(unsigned long)failures);
        return failures?1:0;
    }
}
