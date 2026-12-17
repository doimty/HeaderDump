#import <Foundation/Foundation.h>
#import "HDInjectionScheduler.h"
#import <CoreFoundation/CoreFoundation.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

static atomic_int calls;
static atomic_bool ranOnMain;
static NSUInteger failures;
static void Check(BOOL ok,NSString *message){if(!ok){fprintf(stderr,"FAIL %s\n",message.UTF8String);failures++;}}
static void Pump(NSTimeInterval seconds){
    NSDate *until=[NSDate dateWithTimeIntervalSinceNow:seconds];
    while(until.timeIntervalSinceNow>0)CFRunLoopRunInMode(kCFRunLoopDefaultMode,0.005,true);
}
int main(int argc,const char *argv[]){
    @autoreleasepool {
        if(argc==2 && (strcmp(argv[1],"watchdog-stall")==0 || strcmp(argv[1],"watchdog-return")==0)){
            BOOL stall=strcmp(argv[1],"watchdog-stall")==0;
            static dispatch_source_t watchdog;
            dispatch_queue_t queue=dispatch_queue_create("com.doimty.headerdump.fixture-deadline",DISPATCH_QUEUE_SERIAL);
            watchdog=HDCreateInjectionWatchdog(queue, ^{
                if(stall){for(;;)pause();} // Model a blocked JSON/file operation.
                // A finalizer that already claimed completion returns here.
            });
            if(!watchdog)return 71;
            dispatch_source_set_timer(watchdog,dispatch_time(DISPATCH_TIME_NOW,NSEC_PER_SEC/100),DISPATCH_TIME_FOREVER,0);
            dispatch_resume(watchdog);dispatch_main();
        }
        if(argc!=2 || (strcmp(argv[1],"extension")!=0 && strcmp(argv[1],"application")!=0 && strcmp(argv[1],"late")!=0))return 64;
        BOOL extension=strcmp(argv[1],"extension")==0,late=strcmp(argv[1],"late")==0;
        HDObserveInjectionLaunch(!extension);
        dispatch_block_t task=^{atomic_store(&ranOnMain,NSThread.isMainThread);atomic_fetch_add(&calls,1);};
        if(!late)HDAfterInjectionLaunch(task);
        // Neither registration nor a main-queue turn permits a UIKit app to
        // dump before launch. Extensions require the first idle run-loop turn.
        Check(atomic_load(&calls)==0,@"Registering metadata work never invokes it synchronously");
        if(!extension){
            Pump(0.05);Check(atomic_load(&calls)==0,@"A queued main-thread turn alone cannot bypass UIApplication launch");
            [NSNotificationCenter.defaultCenter postNotificationName:@"UIApplicationDidFinishLaunchingNotification" object:nil];
            Check(atomic_load(&calls)==0,@"Posting launch does not execute metadata within its notification stack");
            if(late){Pump(0.05);HDAfterInjectionLaunch(task);}
            [NSNotificationCenter.defaultCenter postNotificationName:@"UIApplicationDidBecomeActiveNotification" object:nil];
        }
        Pump(0.2);
        Check(atomic_load(&calls)==1 && !atomic_load(&ranOnMain),@"Launch gating schedules exactly one task on a background queue, including late request preparation");
        HDAfterInjectionLaunch(task);
        if(!extension)[NSNotificationCenter.defaultCenter postNotificationName:@"UIApplicationDidBecomeActiveNotification" object:nil];
        Pump(0.05);Check(atomic_load(&calls)==1,@"Duplicate lifecycle events and task registration do not start a second dump");
        fprintf(stderr,"Injection scheduler %s: %s (%lu failures)\n",argv[1],failures?"FAILED":"passed",(unsigned long)failures);
        return failures?1:0;
    }
}
