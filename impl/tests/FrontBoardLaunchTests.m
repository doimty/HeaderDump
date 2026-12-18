#undef kill
#undef clock_gettime
#undef dispatch_semaphore_wait
#import <Foundation/Foundation.h>
#import "HDumpLaunch.h"
#import "HDumpFiles.h"
#import "HDumpProcess.h"
#include <mach/mach.h>
#include <errno.h>
#include <stdio.h>
#include <unistd.h>

// A host-only service supplies the private selectors used by the production
// launcher. It never starts or terminates a process; getpid() is only an identity.
typedef enum {Success,ServiceError,SubmissionException,Cancelled,PIDException,CancelledDuringPortCreation,CancelledDuringPIDQuery,LateSubmission,ReplyBeforeDeadline,ReplyAtDeadline,ReplyAfterDeadline,CancelledLateReply,OldExitedDuringKill,OldExitedDuringProbe,OldExitBeforeError,OldInaccessible,CancelledDuringOldExit} Scenario;
typedef enum {ClientPort,NullClientPort,OnlyNoPort,NoFallback} LaunchAPI;
static BOOL interrupted;
static double fixtureClock;
static NSUInteger killCalls;
static unsigned previousExitPhase;
static pid_t previousPID;
static BOOL previousExitObserved,unexpectedPreviousSignal;
static NSUInteger previousSignals,previousProbes,previousLateProbes;
int HDTestKill(pid_t pid,int signal){
    killCalls++;
    if(!previousExitPhase){errno=ESRCH;return -1;}
    if(pid!=previousPID || (signal!=SIGKILL && signal!=0)){unexpectedPreviousSignal=YES;errno=EINVAL;return -1;}
    if(previousExitObserved){previousLateProbes++;return 0;} // The old number now exists again.
    if(signal==SIGKILL){
        previousSignals++;
        if(previousExitPhase==1){previousExitObserved=YES;errno=ESRCH;return -1;}
        return 0;
    }
    previousProbes++;
    if(previousExitPhase==4){errno=EPERM;return -1;}
    previousExitObserved=YES;
    if(previousExitPhase==5)interrupted=YES;
    errno=ESRCH;return -1;
}
BOOL HDInterrupted(void){return interrupted;}
int HDInterruptionStatus(void){return 143;}
NSString *HDHostPath(NSString *path){return path;}
NSString *HDRealPath(NSString *path){return path;}
NSError *HDError(NSInteger code,NSString *message){return [NSError errorWithDomain:@"HeaderDump" code:code userInfo:@{NSLocalizedDescriptionKey:message}];}

@interface FBSSystemService : NSObject
@property(nonatomic) Scenario scenario;
@property(nonatomic) LaunchAPI api;
@property(nonatomic) BOOL submitted;
@property(nonatomic) BOOL usedPortless;
@property(nonatomic) NSUInteger pidQueries;
@property(nonatomic) NSUInteger portQueries;
@property(nonatomic) mach_port_t client;
@property(nonatomic,copy) NSDictionary *options;
+ (instancetype)sharedService;
- (mach_port_t)createClientPort;
- (pid_t)pidForApplication:(NSString *)identifier;
- (void)openApplication:(NSString *)identifier options:(NSDictionary *)options clientPort:(mach_port_t)port withResult:(void (^)(NSError *))result;
- (void)openApplication:(NSString *)identifier options:(NSDictionary *)options withResult:(void (^)(NSError *))result;
@end
static FBSSystemService *service;
int HDTestFBSClockGettime(clockid_t clock,struct timespec *time){
    if(clock!=CLOCK_MONOTONIC)return clock_gettime(clock,time);
    time->tv_sec=(time_t)fixtureClock;time->tv_nsec=(long)((fixtureClock-time->tv_sec)*1e9);return 0;
}
long HDTestFBSSemaphoreWait(dispatch_semaphore_t semaphore,dispatch_time_t timeout){
    long result=dispatch_semaphore_wait(semaphore,timeout);
    if(result==0){
        if(service.scenario==ReplyBeforeDeadline)fixtureClock=20.999;
        if(service.scenario==ReplyAtDeadline)fixtureClock=21;
        if(service.scenario==ReplyAfterDeadline || service.scenario==CancelledLateReply)fixtureClock=22;
        if(service.scenario==CancelledLateReply)interrupted=YES;
    }
    return result;
}
@implementation FBSSystemService
+ (instancetype)sharedService{return service;}
- (BOOL)respondsToSelector:(SEL)selector{
    if(self.api==OnlyNoPort && (selector==@selector(createClientPort) || selector==@selector(openApplication:options:clientPort:withResult:)))return NO;
    if(self.api==NoFallback && selector==@selector(openApplication:options:withResult:))return NO;
    return [super respondsToSelector:selector];
}
- (mach_port_t)createClientPort{
    self.portQueries++;
    if(self.scenario==CancelledDuringPortCreation)interrupted=YES;
    if(self.api==NullClientPort || self.api==NoFallback)return MACH_PORT_NULL;
    mach_port_t port=MACH_PORT_NULL;
    if(mach_port_allocate(mach_task_self(),MACH_PORT_RIGHT_RECEIVE,&port)!=KERN_SUCCESS)return MACH_PORT_NULL;
    if(mach_port_insert_right(mach_task_self(),port,port,MACH_MSG_TYPE_MAKE_SEND)!=KERN_SUCCESS){mach_port_destroy(mach_task_self(),port);return MACH_PORT_NULL;}
    self.client=port;return port;
}
- (pid_t)pidForApplication:(NSString *)identifier{
    (void)identifier;
    self.pidQueries++;
    if(self.scenario==CancelledDuringPIDQuery && !self.submitted){interrupted=YES;return getpid();}
    if(!self.submitted)return previousExitPhase?previousPID:0;
    if(self.scenario==PIDException)@throw [NSException exceptionWithName:@"HDPIDFixture" reason:@"PID query failed" userInfo:nil];
    return getpid();
}
- (void)openApplication:(NSString *)identifier options:(NSDictionary *)options clientPort:(mach_port_t)port withResult:(void (^)(NSError *))result{
    (void)identifier;(void)port;self.submitted=YES;self.options=options;
    if(self.scenario==SubmissionException)@throw [NSException exceptionWithName:@"HDSubmitFixture" reason:@"Submission failed" userInfo:nil];
    if(self.scenario==Cancelled)interrupted=YES;
    if(self.scenario==LateSubmission)fixtureClock=22;
    result(self.scenario==ServiceError || self.scenario==OldExitBeforeError?HDError(71,@"Service rejected launch"):nil);
}
- (void)openApplication:(NSString *)identifier options:(NSDictionary *)options withResult:(void (^)(NSError *))result{
    self.usedPortless=YES;
    [self openApplication:identifier options:options clientPort:MACH_PORT_NULL withResult:result];
}
@end

static NSUInteger failures;
static void Check(BOOL ok,NSString *message){if(!ok){fprintf(stderr,"FAIL %s\n",message.UTF8String);failures++;}}
static void Run(Scenario scenario,LaunchAPI api){
    interrupted=NO;fixtureClock=1;killCalls=0;service=[FBSSystemService new];service.scenario=scenario;service.api=api;
    previousExitPhase=scenario==OldExitedDuringKill?1:scenario==OldExitedDuringProbe?2:scenario==OldExitBeforeError?3:scenario==OldInaccessible?4:scenario==CancelledDuringOldExit?5:0;
    previousPID=getpid()==4242?4243:4242;
    previousExitObserved=unexpectedPreviousSignal=NO;previousSignals=previousProbes=previousLateProbes=0;
    NSDictionary *environment=@{@"DYLD_INSERT_LIBRARIES":@"/fixture/libhdumpruntime.dylib"};
    pid_t pid=0;NSError *error=nil;BOOL launched=NO,caught=NO;
    @try{launched=HDLaunchAppViaFBS(@"com.example.fixture",environment,&pid,&error);}
    @catch(NSException *exception){caught=YES;Check([exception.name hasPrefix:@"HD"],@"Expected fixture exception");}
    BOOL throws=scenario==SubmissionException || scenario==PIDException;
    Check(caught==throws,@"Launch exceptions unwind to the caller");
    if(!throws){
        BOOL success=(scenario==Success || scenario==ReplyBeforeDeadline || scenario==OldExitedDuringKill || scenario==OldExitedDuringProbe) && api!=NoFallback;
        Check(launched==success,@"Service reply/cancellation and API availability control success");
        BOOL cancelled=scenario==Cancelled || scenario==CancelledDuringPortCreation || scenario==CancelledDuringPIDQuery || scenario==CancelledLateReply || scenario==CancelledDuringOldExit;
        BOOL expired=scenario==LateSubmission || scenario==ReplyAtDeadline || scenario==ReplyAfterDeadline;
        Check(success?error==nil:error.code==(cancelled?143:expired?124:71),@"Service failure, response expiry and cancellation retain their code");
        if(expired)Check([error.localizedDescription isEqualToString:@"FrontBoard did not answer the launch request."],@"Late submission or reply retains the bounded launch-response timeout diagnostic");
    }
    BOOL previousRefusal=scenario==OldInaccessible || scenario==CancelledDuringOldExit;
    BOOL expectedSubmission=scenario!=CancelledDuringPortCreation && scenario!=CancelledDuringPIDQuery && !previousRefusal && api!=NoFallback;
    Check(service.submitted==expectedSubmission,@"Cancellation during PID lookup/port creation and a missing fallback never submit an app launch");
    if(previousExitPhase){
        Check(!unexpectedPreviousSignal && previousSignals==1 && previousProbes==(previousExitPhase==1?0u:1u) && previousLateProbes==0 && killCalls==previousSignals+previousProbes,@"The first ESRCH releases the old identity without a second probe, including a later numeric PID reuse");
        Check(previousExitObserved==(scenario!=OldInaccessible),@"EPERM does not establish the previous app's exit");
    }else Check(killCalls==0,@"Cancellation during the initial PID lookup never terminates or probes the existing application process");
    if(!expectedSubmission)Check(service.pidQueries==1,@"An unsubmitted launch performs only the initial PID query, never taking ownership of a later unrelated process");
    Check(service.usedPortless==(expectedSubmission && api!=ClientPort),@"Null/missing client-port APIs use the port-less fallback; a valid port keeps the port API");
    if(expectedSubmission){
        BOOL foundEnvironment=NO;
        // Symbols may be available on a future host SDK; inspect values without
        // assuming that HDFBSKey selected the hard-coded fallback key strings.
        for(id value in service.options.allValues)if([value isKindOfClass:NSDictionary.class]){
            NSArray *values=[value allValues];
            if([values containsObject:environment] && [values containsObject:@[]])foundEnvironment=YES;
        }
        Check(foundEnvironment,@"Both FrontBoard selectors preserve the runtime injection environment");
    }
    Check(pid==(!expectedSubmission || scenario==PIDException?0:getpid()),@"Observed new PID reaches caller cleanup only after submission, including error, cancellation and exception");
    Check(service.portQueries==(api==OnlyNoPort || scenario==CancelledDuringPIDQuery || previousRefusal?0u:1u),@"Cancellation or an inaccessible previous process returns before client-port creation, including the null-port API");
    mach_port_t port=service.client;mach_port_urefs_t references=0;
    Check((port!=MACH_PORT_NULL)==(api==ClientPort && scenario!=CancelledDuringPIDQuery && !previousRefusal),@"Host fixture creates a client port only for the port API after the previous-process checks");
    if(port!=MACH_PORT_NULL){
        kern_return_t status=mach_port_get_refs(mach_task_self(),port,MACH_PORT_RIGHT_SEND,&references);
        Check(status==KERN_INVALID_RIGHT || (status==KERN_SUCCESS && references==0),@"Launch client send right is released on every exit, including pre-submission cancellation and PID-query exceptions");
        mach_port_destroy(mach_task_self(),port);
    }
    service=nil;interrupted=NO;fixtureClock=0;previousExitPhase=0;
}
int main(void){
    @autoreleasepool{
        for(LaunchAPI api=ClientPort;api<=OnlyNoPort;api++){
            Run(Success,api);Run(ServiceError,api);Run(SubmissionException,api);Run(Cancelled,api);Run(PIDException,api);Run(CancelledDuringPIDQuery,api);
            Run(LateSubmission,api);Run(ReplyBeforeDeadline,api);Run(ReplyAtDeadline,api);Run(ReplyAfterDeadline,api);Run(CancelledLateReply,api);
            Run(OldExitedDuringKill,api);Run(OldExitedDuringProbe,api);Run(OldExitBeforeError,api);Run(OldInaccessible,api);Run(CancelledDuringOldExit,api);
        }
        Run(Success,NoFallback);Run(CancelledDuringPIDQuery,NoFallback);Run(CancelledDuringPortCreation,ClientPort);Run(CancelledDuringPortCreation,NullClientPort);Run(CancelledDuringPortCreation,NoFallback);
        fprintf(stderr,"FrontBoard launcher: %s (%lu failures)\n",failures?"FAILED":"passed",(unsigned long)failures);
        return failures?1:0;
    }
}
