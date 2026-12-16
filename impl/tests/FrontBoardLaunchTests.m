#import <Foundation/Foundation.h>
#import "HDumpLaunch.h"
#import "HDumpFiles.h"
#import "HDumpProcess.h"
#include <mach/mach.h>
#include <stdio.h>
#include <unistd.h>

// A host-only service supplies the private selectors used by the production
// launcher. It never starts or terminates a process; getpid() is only an identity.
typedef enum {Success,ServiceError,SubmissionException,Cancelled,PIDException} Scenario;
static BOOL interrupted;
BOOL HDInterrupted(void){return interrupted;}
int HDInterruptionStatus(void){return 143;}
NSString *HDHostPath(NSString *path){return path;}
NSString *HDRealPath(NSString *path){return path;}
NSError *HDError(NSInteger code,NSString *message){return [NSError errorWithDomain:@"HeaderDump" code:code userInfo:@{NSLocalizedDescriptionKey:message}];}

@interface FBSSystemService : NSObject
@property(nonatomic) Scenario scenario;
@property(nonatomic) BOOL submitted;
@property(nonatomic) mach_port_t client;
+ (instancetype)sharedService;
- (mach_port_t)createClientPort;
- (pid_t)pidForApplication:(NSString *)identifier;
- (void)openApplication:(NSString *)identifier options:(NSDictionary *)options clientPort:(mach_port_t)port withResult:(void (^)(NSError *))result;
@end
static FBSSystemService *service;
@implementation FBSSystemService
+ (instancetype)sharedService{return service;}
- (mach_port_t)createClientPort{
    mach_port_t port=MACH_PORT_NULL;
    if(mach_port_allocate(mach_task_self(),MACH_PORT_RIGHT_RECEIVE,&port)!=KERN_SUCCESS)return MACH_PORT_NULL;
    if(mach_port_insert_right(mach_task_self(),port,port,MACH_MSG_TYPE_MAKE_SEND)!=KERN_SUCCESS){mach_port_destroy(mach_task_self(),port);return MACH_PORT_NULL;}
    self.client=port;return port;
}
- (pid_t)pidForApplication:(NSString *)identifier{
    (void)identifier;
    if(!self.submitted)return 0; // No previous process, so production never calls kill().
    if(self.scenario==PIDException)@throw [NSException exceptionWithName:@"HDPIDFixture" reason:@"PID query failed" userInfo:nil];
    return getpid();
}
- (void)openApplication:(NSString *)identifier options:(NSDictionary *)options clientPort:(mach_port_t)port withResult:(void (^)(NSError *))result{
    (void)identifier;(void)options;(void)port;self.submitted=YES;
    if(self.scenario==SubmissionException)@throw [NSException exceptionWithName:@"HDSubmitFixture" reason:@"Submission failed" userInfo:nil];
    if(self.scenario==Cancelled)interrupted=YES;
    result(self.scenario==ServiceError?HDError(71,@"Service rejected launch"):nil);
}
@end

static NSUInteger failures;
static void Check(BOOL ok,NSString *message){if(!ok){fprintf(stderr,"FAIL %s\n",message.UTF8String);failures++;}}
static void Run(Scenario scenario){
    interrupted=NO;service=[FBSSystemService new];service.scenario=scenario;
    pid_t pid=0;NSError *error=nil;BOOL launched=NO,caught=NO;
    @try{launched=HDLaunchAppViaFBS(@"com.example.fixture",@{},&pid,&error);}
    @catch(NSException *exception){caught=YES;Check([exception.name hasPrefix:@"HD"],@"Expected fixture exception");}
    BOOL throws=scenario==SubmissionException || scenario==PIDException;
    Check(caught==throws,@"Launch exceptions unwind to the caller");
    if(!throws){
        Check(launched==(scenario==Success),@"Service reply/cancellation controls success");
        Check(scenario==Success?error==nil:error.code==(scenario==Cancelled?143:71),@"Service failure and cancellation retain their code");
    }
    Check(pid==(scenario==PIDException?0:getpid()),@"Observed new PID reaches caller cleanup on success, error, cancellation and submission exception");
    mach_port_t port=service.client;mach_port_urefs_t references=0;
    Check(port!=MACH_PORT_NULL,@"Host fixture created a client port");
    kern_return_t status=mach_port_get_refs(mach_task_self(),port,MACH_PORT_RIGHT_SEND,&references);
    Check(status==KERN_INVALID_RIGHT || (status==KERN_SUCCESS && references==0),@"Launch client send right is released on every exit, including PID-query exceptions");
    if(port!=MACH_PORT_NULL)mach_port_destroy(mach_task_self(),port);
    service=nil;interrupted=NO;
}
int main(void){
    @autoreleasepool{
        Run(Success);Run(ServiceError);Run(SubmissionException);Run(Cancelled);Run(PIDException);
        fprintf(stderr,"FrontBoard launcher: %s (%lu failures)\n",failures?"FAILED":"passed",(unsigned long)failures);
        return failures?1:0;
    }
}
