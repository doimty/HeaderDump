#import "HDInjectionScheduler.h"
#import <CoreFoundation/CoreFoundation.h>
#import <dispatch/dispatch.h>
#include <limits.h>
#include <unistd.h>

static dispatch_queue_t hdLaunchGate,hdMetadataQueue;
static BOOL hdLaunchReady,hdTaskStarted;
static dispatch_block_t hdPendingTask;
// These two fields are read/written only by the main queue/run-loop callbacks.
static NSUInteger hdMainRunLoopDepth;
static BOOL hdLifecycleObserved;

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
    // A nested run loop can drain this block before the launch stack unwinds.
    // It records the lifecycle event; the outermost idle observer opens the gate.
    dispatch_async(dispatch_get_main_queue(), ^{
        hdLifecycleObserved=YES;
    });
}
void HDObserveInjectionLaunch(BOOL application) {
    HDLaunchQueues();
    // Installed before main(), so entry/exit events track every main-loop
    // nesting level. A launch callback pumping a nested loop is not completion.
    // Count entry before other observers can enter nested loops, but wait for
    // the last idle/exit observer before testing readiness or leaving a level.
    CFRunLoopObserverRef entry=CFRunLoopObserverCreateWithHandler(kCFAllocatorDefault,kCFRunLoopEntry,true,LONG_MIN,^(CFRunLoopObserverRef current,CFRunLoopActivity activity){
        (void)current;(void)activity;hdMainRunLoopDepth++;
    });
    CFRunLoopObserverRef observer=CFRunLoopObserverCreateWithHandler(kCFAllocatorDefault,kCFRunLoopExit|kCFRunLoopBeforeWaiting,true,LONG_MAX,^(CFRunLoopObserverRef current,CFRunLoopActivity activity){
        if(activity==kCFRunLoopExit){if(hdMainRunLoopDepth)hdMainRunLoopDepth--;return;}
        if(hdMainRunLoopDepth!=1 || (application && !hdLifecycleObserved))return;
        CFRunLoopObserverInvalidate(entry);CFRunLoopObserverInvalidate(current);
        dispatch_async(hdLaunchGate, ^{hdLaunchReady=YES;HDStartReadyTask();});
    });
    if(entry && observer){CFRunLoopAddObserver(CFRunLoopGetMain(),entry,kCFRunLoopCommonModes);CFRunLoopAddObserver(CFRunLoopGetMain(),observer,kCFRunLoopCommonModes);}
    if(entry)CFRelease(entry);if(observer)CFRelease(observer);
    if(application){
        // Notification names are strings deliberately: querying UIApplication
        // or UIScreen here would itself send a message during dyld initialization.
        NSNotificationCenter *center=NSNotificationCenter.defaultCenter;
        for(NSString *name in @[@"UIApplicationDidFinishLaunchingNotification",@"UIApplicationDidBecomeActiveNotification"])
            [center addObserverForName:name object:nil queue:nil usingBlock:^(__unused NSNotification *note){HDLaunchReturned();}];
    }
}
void HDAfterInjectionLaunch(dispatch_block_t task) {
    HDLaunchQueues();
    dispatch_async(hdLaunchGate, ^{
        if(hdTaskStarted || hdPendingTask)return;
        hdPendingTask=[task copy];HDStartReadyTask();
    });
}
dispatch_source_t HDCreateInjectionWatchdog(dispatch_queue_t queue,BOOL (^claimTimeout)(void),dispatch_block_t reportTimeout) {
    dispatch_source_t source=dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER,0,0,queue);
    if(!source)return nil;
    dispatch_queue_t terminationQueue=dispatch_queue_create("com.doimty.headerdump.hard-deadline",DISPATCH_QUEUE_SERIAL);
    __block int completionWon=0;
    dispatch_source_set_event_handler(source, ^{
        // Arm this before any Foundation call or finalizer lock/claim. The
        // diagnostic path can itself block in JSON encoding or filesystem I/O.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,NSEC_PER_SEC),terminationQueue, ^{if(!__atomic_load_n(&completionWon,__ATOMIC_ACQUIRE))_exit(124);});
        if(!claimTimeout()){__atomic_store_n(&completionWon,1,__ATOMIC_RELEASE);return;}
        reportTimeout();
        // A finalizer may already own completion and make reporting return.
        // Do not leave it another second to publish success after expiry.
        _exit(124);
    });
    return source;
}
