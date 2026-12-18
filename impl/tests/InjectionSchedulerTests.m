#import <Foundation/Foundation.h>
#import "HDInjectionScheduler.h"
#import <CoreFoundation/CoreFoundation.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdio.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

static atomic_int calls,completed;
static atomic_bool ranOnMain,mainResponsive;
static NSUInteger failures;
static void Check(BOOL ok,NSString *message){if(!ok){fprintf(stderr,"FAIL %s\n",message.UTF8String);failures++;}}
static void Pump(NSTimeInterval seconds){
    NSDate *until=[NSDate dateWithTimeIntervalSinceNow:seconds];
    while(until.timeIntervalSinceNow>0)CFRunLoopRunInMode(kCFRunLoopDefaultMode,0.005,true);
}
int main(int argc,const char *argv[]){
    @autoreleasepool {
        if(argc==2 && (strcmp(argv[1],"watchdog-stall")==0 || strcmp(argv[1],"watchdog-return")==0 || strcmp(argv[1],"watchdog-committed")==0 || strcmp(argv[1],"watchdog-claim-stall")==0)){
            BOOL stall=strcmp(argv[1],"watchdog-stall")==0;
            BOOL committed=strcmp(argv[1],"watchdog-committed")==0,claimStall=strcmp(argv[1],"watchdog-claim-stall")==0;
            static dispatch_source_t watchdog;
            dispatch_queue_t queue=dispatch_queue_create("com.doimty.headerdump.fixture-deadline",DISPATCH_QUEUE_SERIAL);
            watchdog=HDCreateInjectionWatchdog(queue, ^BOOL{
                int observed=atomic_fetch_add(&calls,1);
                if(claimStall && observed==0)for(;;)pause();
                return !committed;
            }, ^{
                if(committed)_exit(98);
                if(stall){for(;;)pause();} // Model a blocked JSON/file operation.
                // A finalizer that already claimed completion returns here.
                // Model it completing during the old one-second grace: the
                // watchdog must exit 124 before this late publisher can run.
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW,NSEC_PER_SEC/10),dispatch_get_global_queue(QOS_CLASS_DEFAULT,0), ^{_exit(99);});
            });
            if(!watchdog)return 71;
            dispatch_source_set_timer(watchdog,dispatch_time(DISPATCH_TIME_NOW,NSEC_PER_SEC/100),DISPATCH_TIME_FOREVER,0);
            if(committed)dispatch_after(dispatch_time(DISPATCH_TIME_NOW,2*NSEC_PER_SEC),dispatch_get_global_queue(QOS_CLASS_DEFAULT,0), ^{_exit(atomic_load(&calls)==1?0:97);});
            dispatch_resume(watchdog);dispatch_main();
        }
        if(argc!=2 || (strcmp(argv[1],"extension")!=0 && strcmp(argv[1],"application")!=0 && strcmp(argv[1],"active")!=0 && strcmp(argv[1],"late")!=0 && strcmp(argv[1],"nested")!=0))return 64;
        BOOL extension=strcmp(argv[1],"extension")==0,late=strcmp(argv[1],"late")==0,active=strcmp(argv[1],"active")==0,nested=strcmp(argv[1],"nested")==0;
        HDObserveInjectionLaunch(!extension);
        dispatch_block_t task=^{
            atomic_store(&ranOnMain,NSThread.isMainThread);
            atomic_fetch_add(&calls,1);
            dispatch_semaphore_t mainTurn=dispatch_semaphore_create(0);
            dispatch_async(dispatch_get_main_queue(), ^{dispatch_semaphore_signal(mainTurn);});
            atomic_store(&mainResponsive,dispatch_semaphore_wait(mainTurn,dispatch_time(DISPATCH_TIME_NOW,2*NSEC_PER_SEC))==0);
            atomic_fetch_add(&completed,1);
        };
        if(!late)HDAfterInjectionLaunch(task);
        // Neither registration nor a main-queue turn permits a UIKit app to
        // dump before launch. Extensions require the first idle run-loop turn.
        Check(atomic_load(&calls)==0,@"Registering metadata work never invokes it synchronously");
        __block BOOL nestedObserved=NO;
        if(nested){
            CFRunLoopPerformBlock(CFRunLoopGetMain(),kCFRunLoopCommonModes, ^{
                [NSNotificationCenter.defaultCenter postNotificationName:@"UIApplicationDidFinishLaunchingNotification" object:nil];
                // The original startup source is still on the stack. A nested
                // run loop can drain the queued main block and become idle.
                Pump(0.1);
                Check(atomic_load(&calls)==0,@"A nested startup run loop cannot begin metadata before the outer source returns");
                nestedObserved=YES;
            });
            CFRunLoopWakeUp(CFRunLoopGetMain());
        }else if(!extension){
            Pump(0.05);Check(atomic_load(&calls)==0,@"A queued main-thread turn alone cannot bypass UIApplication launch");
            // Each process delivers only one lifecycle event. Requiring both
            // would strand background-launched apps or lose activation fallback.
            [NSNotificationCenter.defaultCenter postNotificationName:active?@"UIApplicationDidBecomeActiveNotification":@"UIApplicationDidFinishLaunchingNotification" object:nil];
            // Leave background queues free to run while the posting main
            // thread has not yet returned to its queue/run loop.
            struct timespec pause={.tv_nsec=50000000};nanosleep(&pause,NULL);
            Check(atomic_load(&calls)==0,@"Posting launch does not execute metadata within its notification stack");
            if(late){Pump(0.05);HDAfterInjectionLaunch(task);}
        }
        NSDate *until=[NSDate dateWithTimeIntervalSinceNow:3];
        while(!atomic_load(&completed) && until.timeIntervalSinceNow>0)Pump(0.005);
        if(nested)Check(nestedObserved,@"The nested-loop launch source ran before metadata completion");
        Check(atomic_load(&calls)==1 && !atomic_load(&ranOnMain),@"Launch gating schedules exactly one task on a background queue, including late request preparation");
        Check(atomic_load(&completed)==1 && atomic_load(&mainResponsive),@"Main-queue work remains responsive while the background metadata task is running");
        HDAfterInjectionLaunch(task);
        if(!extension)for(NSString *name in @[@"UIApplicationDidFinishLaunchingNotification",@"UIApplicationDidBecomeActiveNotification"])
            [NSNotificationCenter.defaultCenter postNotificationName:name object:nil];
        Pump(0.05);Check(atomic_load(&calls)==1,@"Duplicate lifecycle events and task registration do not start a second dump");
        fprintf(stderr,"Injection scheduler %s: %s (%lu failures)\n",argv[1],failures?"FAILED":"passed",(unsigned long)failures);
        return failures?1:0;
    }
}
