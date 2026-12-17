#import "HDInjectionScheduler.h"
#import <CoreFoundation/CoreFoundation.h>
#import <dispatch/dispatch.h>
#include <unistd.h>

static dispatch_queue_t hdLaunchGate,hdMetadataQueue;
static BOOL hdLaunchReady,hdTaskStarted;
static dispatch_block_t hdPendingTask;

static void HDLaunchQueues(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        hdLaunchGate=dispatch_queue_create("com.doimty.headerdump.launch-gate",DISPATCH_QUEUE_SERIAL);
        dispatch_queue_attr_t attributes=dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL,QOS_CLASS_UTILITY,0);
        hdMetadataQueue=dispatch_queue_create("com.doimty.headerdump.metadata",attributes);
    });
}
static void HDStartReadyTask(void) {
    if(!hdLaunchReady || hdTaskStarted || !hdPendingTask)return;
    hdTaskStarted=YES;dispatch_block_t task=hdPendingTask;hdPendingTask=nil;
    dispatch_async(hdMetadataQueue,task);
}
static void HDLaunchReturned(void) {
    // The notification may be posted inside UIApplication's launch stack. Wait
    // for that stack to unwind; nothing here synchronously waits on main.
    dispatch_async(dispatch_get_main_queue(), ^{
        dispatch_async(hdLaunchGate, ^{hdLaunchReady=YES;HDStartReadyTask();});
    });
}
void HDObserveInjectionLaunch(BOOL application) {
    HDLaunchQueues();
    if(application){
        // Notification names are strings deliberately: querying UIApplication
        // or UIScreen here would itself send a message during dyld initialization.
        NSNotificationCenter *center=NSNotificationCenter.defaultCenter;
        for(NSString *name in @[@"UIApplicationDidFinishLaunchingNotification",@"UIApplicationDidBecomeActiveNotification"])
            [center addObserverForName:name object:nil queue:nil usingBlock:^(__unused NSNotification *note){HDLaunchReturned();}];
    }else{
        // Extensions and non-UIKit hosts have no UIApplication lifecycle. Their
        // entry point must run and reach the main run loop before work can start.
        CFRunLoopObserverRef observer=CFRunLoopObserverCreateWithHandler(kCFAllocatorDefault,kCFRunLoopBeforeWaiting,false,0,^(CFRunLoopObserverRef unused,CFRunLoopActivity activity){
            (void)unused;(void)activity;HDLaunchReturned();
        });
        if(observer){CFRunLoopAddObserver(CFRunLoopGetMain(),observer,kCFRunLoopCommonModes);CFRelease(observer);}
    }
}
void HDAfterInjectionLaunch(dispatch_block_t task) {
    HDLaunchQueues();
    dispatch_async(hdLaunchGate, ^{
        if(hdTaskStarted || hdPendingTask)return;
        hdPendingTask=[task copy];HDStartReadyTask();
    });
}
dispatch_source_t HDCreateInjectionWatchdog(dispatch_queue_t queue,dispatch_block_t reportTimeout) {
    dispatch_source_t source=dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER,0,0,queue);
    if(!source)return nil;
    dispatch_queue_t terminationQueue=dispatch_queue_create("com.doimty.headerdump.hard-deadline",DISPATCH_QUEUE_SERIAL);
    dispatch_source_set_event_handler(source, ^{
        // Arm this before any Foundation call or finalizer lock/claim. The
        // diagnostic path can itself block in JSON encoding or filesystem I/O.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,NSEC_PER_SEC),terminationQueue, ^{_exit(124);});
        reportTimeout();
    });
    return source;
}
