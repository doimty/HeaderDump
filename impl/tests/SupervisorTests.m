#import <Foundation/Foundation.h>
#import "HDumpProcess.h"
#import "HDumpFiles.h"
#import "HDumpLaunch.h"
#include <errno.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/socket.h>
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
typedef enum {Valid,Missing,Duplicate,BadDigest,Premature,Truncated,Timeout} Scenario;
static NSUInteger failures;
static BOOL Transfer(int fd,void *bytes,size_t length,BOOL writing){
    uint8_t *cursor=bytes;
    while(length){ssize_t count=writing?write(fd,cursor,length):read(fd,cursor,length);if(count<0 && errno==EINTR)continue;if(count<=0)return NO;cursor+=count;length-=(size_t)count;}
    return YES;
}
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
        if(scenario==Truncated){uint32_t partial=UINT32_MAX;Transfer(channel[1],&partial,sizeof(partial),YES);close(channel[1]);_exit(0);}
        int result=Transition(channel[1],scenario==BadDigest);
        if(scenario==Duplicate && !result)result=Transition(channel[1],NO);
        close(channel[1]);_exit(result);
    }
    close(channel[1]);
    if(child<0){close(channel[0]);failures++;return;}
    NSArray *jobs=scenario==Premature?@[@{@"executable":@"/unused/Fixture.app/Fixture"}]:@[];
    int result=HDSupervise(child,channel[0],jobs,@"",@"spawn",scenario==Timeout?0.1:5);
    if(result!=expected){fprintf(stderr,"FAIL %s: %d (expected %d)\n",name.UTF8String,result,expected);failures++;}
}
int main(void){
    @autoreleasepool {
        HDInstallSignalHandlers();
        Run(Valid,0,@"Finalize then exit");Run(Missing,71,@"Zero exit without finalization");
        Run(Duplicate,77,@"Repeated finalization");Run(BadDigest,77,@"Nonzero finalization digest");
        Run(Premature,77,@"Pending injection jobs");Run(Truncated,71,@"Truncated request");
        Run(Timeout,124,@"Metadata watchdog terminates worker");
        fprintf(stderr,"Supervisor: %s (%lu failures)\n",failures?"FAILED":"passed",(unsigned long)failures);
        return failures?1:0;
    }
}
