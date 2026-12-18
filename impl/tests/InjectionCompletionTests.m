#import <Foundation/Foundation.h>
#import "HDumpFiles.h"
#import "HDumpRuntime.h"
#import "HDumpDeadlines.h"
#import "HDInjectionScheduler.h"
#include <stdatomic.h>
#include <stdbool.h>
#include <stdint.h>
#include <string.h>
#include <unistd.h>

// CI extracts the exact finalizer and request runner. Clock/credentials, launch
// readiness, metadata and timer delivery are host boundaries. Filesystem/JSON
// stay real; the JSON shim advances the clock or injects serialization failures.
// The constructor and target metadata implementation are never linked/run here.
static atomic_bool hdFinished;
static int hdCompletionState=-1;
static double hdLaunchDeadline,fixtureClock;
static NSString *fixtureScenario,*fixtureDirectory;
static NSUInteger fixtureJSONCalls;
static double HDFixtureMetadataDeadline(void){return HD_RUNTIME_LAUNCH_BUDGET_SECONDS-1+HD_METADATA_BUDGET_SECONDS;}
static void HDFixtureExpireAfterDone(void){
    // HDWriteJSON and summary writes stay real. The host boundary chooses the
    // otherwise concurrent timeout immediately after a success marker write.
    if([fixtureScenario isEqualToString:@"completion-watchdog-done"] && access([fixtureDirectory stringByAppendingPathComponent:@"done.json"].fileSystemRepresentation,F_OK)==0){
        if(!HDExpireRuntimeCompletion(hdCompletionState))_exit(95);
    }
}
static double HDInjectionClock(void){
    HDFixtureExpireAfterDone();
    // Observe the real staging rename before choosing its returned clock. A
    // delayed timer must not hide a missing post-rename check in production.
    if([fixtureScenario hasSuffix:@"-commit"] && access([fixtureDirectory stringByAppendingPathComponent:@".terminal/finishing.json"].fileSystemRepresentation,F_OK)==0)
        fixtureClock=HDFixtureMetadataDeadline()+([fixtureScenario containsString:@"-expired-"]?1:[fixtureScenario containsString:@"-deadline-"]?0:-1);
    // Expire only once the selected real output is on disk. No writer is replaced.
    if([fixtureScenario hasPrefix:@"completion-"] && [fixtureScenario hasSuffix:@"-write"]){
        NSString *leaf=[fixtureScenario hasSuffix:@"-done-write"]?@"done.json":@"summary.json";
        if(access([fixtureDirectory stringByAppendingPathComponent:leaf].fileSystemRepresentation,F_OK)==0)
            fixtureClock=HDFixtureMetadataDeadline()+([fixtureScenario containsString:@"-expired-"]?1:0);
    }
    return fixtureClock;
}
static BOOL HDCompletionWriteJSON(id object,NSString *path,NSError **error){
    // Keep every ordinary write real, including done.json. Only the receipt's
    // host I/O boundary is stalled; the production one-second backstop must exit
    // without depending on either this writer or the intentionally inert timer.
    if([fixtureScenario isEqualToString:@"completion-receipt-stall"] && [path.lastPathComponent isEqualToString:@"checked.json"])
        for(;;)pause();
    BOOL wrote=HDWriteJSON(object,path,error);
    if(wrote && [path.lastPathComponent isEqualToString:@"checked.json"]){
        if([fixtureScenario isEqualToString:@"completion-receipt-published-stall"])for(;;)pause();
        if([fixtureScenario isEqualToString:@"completion-watchdog-receipt"] && !HDExpireRuntimeCompletion(hdCompletionState))_exit(95);
    }
    return wrote;
}
@interface HDCompletionJSON : NSObject
+ (NSData *)dataWithJSONObject:(id)object options:(NSJSONWritingOptions)options error:(NSError **)error;
@end
@implementation HDCompletionJSON
+ (NSData *)dataWithJSONObject:(id)object options:(NSJSONWritingOptions)options error:(NSError **)error{
    fixtureJSONCalls++;
    BOOL failOnce=[fixtureScenario isEqualToString:@"timeout-encoding-retry"];
    BOOL failAlways=[fixtureScenario isEqualToString:@"timeout-encoding-failure"];
    if(failAlways || (failOnce && fixtureJSONCalls==1)){
        if(error)*error=[NSError errorWithDomain:NSCocoaErrorDomain code:3840 userInfo:@{NSLocalizedDescriptionKey:@"fixture serialization failed"}];
        return nil;
    }
    // A regressed finalizer that drops either state or the original cause must
    // fail before writing a marker. The successful retry still uses real JSON.
    if(failOnce && (fixtureJSONCalls!=2 || [object[@"errorCode"] integerValue]!=124 || ![object[@"error"] isEqual:@"注入导出超时"]))_exit(97);
    // The expired success marker must be absent before failure serialization,
    // rather than remaining visible until the replacement marker is written.
    if([fixtureScenario hasSuffix:@"-done-write"] && ![object[@"ok"] boolValue] && access([fixtureDirectory stringByAppendingPathComponent:@"done.json"].fileSystemRepresentation,F_OK)==0)_exit(96);
    NSData *data=[NSJSONSerialization dataWithJSONObject:object options:options error:error];
    if([fixtureScenario hasPrefix:@"completion-"] && [fixtureScenario hasSuffix:@"-encoding"] && [object[@"ok"] boolValue])
        fixtureClock=HDFixtureMetadataDeadline()+([fixtureScenario containsString:@"-expired-"]?1:0);
    return data;
}
@end
static BOOL HDTestMobileCredentials(NSError **error){(void)error;return YES;}
dispatch_source_t HDCreateInjectionWatchdog(dispatch_queue_t queue,BOOL (^claimTimeout)(void),dispatch_block_t reportTimeout){
    // Exercise the runner's explicit deadline checks even when timer delivery
    // is delayed. A timer callback must not mask a missing/incorrect check.
    // The real watchdog's exit paths have separate scheduler subprocess tests.
    (void)claimTimeout;(void)reportTimeout;
    dispatch_source_t source=dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER,0,0,queue);
    if(source)dispatch_source_set_event_handler(source,^{});
    return source;
}
void HDAfterInjectionLaunch(dispatch_block_t task){
    // Model a readiness delivery after request preparation, without waiting a
    // real launch budget or requiring UIApplication. A nested/late lifecycle is tested
    // independently by InjectionSchedulerTests.
    if(!HDWriteJSON(@{@"registered":@YES},[fixtureDirectory stringByAppendingPathComponent:@"registered.json"],NULL))_exit(74);
    if([fixtureScenario isEqualToString:@"launch-deadline-ready"])fixtureClock=HD_RUNTIME_LAUNCH_BUDGET_SECONDS;
    if([fixtureScenario isEqualToString:@"launch-expired-ready"])fixtureClock=HD_RUNTIME_LAUNCH_BUDGET_SECONDS+1;
    task();
}
NSArray<NSDictionary *> *HDDumpLoadedImages(NSArray<NSDictionary *> *requests,HDProgress progress,BOOL (^shouldContinue)(void),NSError **error){
    (void)requests;(void)progress;(void)error;
    BOOL completion=[fixtureScenario hasPrefix:@"completion-"];
    if((![fixtureScenario isEqualToString:@"launch-timely"] && !completion) || !shouldContinue())_exit(98);
    if(!HDWriteJSON(@{@"entered":@YES},[fixtureDirectory stringByAppendingPathComponent:@"metadata.json"],NULL))_exit(74);
    if([fixtureScenario isEqualToString:@"completion-before-deadline"])fixtureClock=HDFixtureMetadataDeadline()-1;
    if([fixtureScenario isEqualToString:@"completion-deadline-return"])fixtureClock=HDFixtureMetadataDeadline();
    if([fixtureScenario isEqualToString:@"completion-expired-return"])fixtureClock=HDFixtureMetadataDeadline()+1;
    return @[@{@"fixtureMetadata":@YES}];
}
// Substitute only inside the extracted request runner. The linked files helper
// still has its real credential implementation, which this fixture never calls.
#define HDSetMobileCredentials HDTestMobileCredentials
#define NSJSONSerialization HDCompletionJSON
#define HDWriteJSON HDCompletionWriteJSON
#include "HDInjectionCompletion.inc"
#undef HDWriteJSON
#undef NSJSONSerialization
#undef HDSetMobileCredentials

int main(int argc,const char *argv[]){
    @autoreleasepool {
        if(argc!=3)return 64;
        NSString *scenario=@(argv[1]),*directory=@(argv[2]);
        BOOL launch=[scenario isEqualToString:@"launch-timely"] || [scenario isEqualToString:@"launch-deadline-preparation"] || [scenario isEqualToString:@"launch-expired-preparation"] || [scenario isEqualToString:@"launch-deadline-ready"] || [scenario isEqualToString:@"launch-expired-ready"];
        BOOL completion=[@[@"completion-before-deadline",@"completion-deadline-return",@"completion-expired-return",@"completion-deadline-encoding",@"completion-expired-encoding",@"completion-deadline-write",@"completion-expired-write",@"completion-deadline-done-write",@"completion-expired-done-write",@"completion-watchdog-done",@"completion-timely-commit",@"completion-deadline-commit",@"completion-expired-commit",@"completion-receipt-stall",@"completion-receipt-published-stall",@"completion-watchdog-receipt"] containsObject:scenario];
        BOOL timeout=[scenario hasPrefix:@"timeout"],success=[scenario isEqualToString:@"success"];
        if(!launch && !completion && !timeout && !success && ![scenario isEqualToString:@"failure"])return 64;
        fixtureScenario=scenario;
        NSFileManager *fm=NSFileManager.defaultManager;
        if(![fm createDirectoryAtPath:directory withIntermediateDirectories:NO attributes:nil error:nil])return 73;
        if(launch || completion){
            fixtureScenario=scenario;fixtureDirectory=directory;hdLaunchDeadline=HD_RUNTIME_LAUNCH_BUDGET_SECONDS;
            fixtureClock=[scenario isEqualToString:@"launch-expired-preparation"]?HD_RUNTIME_LAUNCH_BUDGET_SECONDS+1:[scenario isEqualToString:@"launch-deadline-preparation"]?HD_RUNTIME_LAUNCH_BUDGET_SECONDS:HD_RUNTIME_LAUNCH_BUDGET_SECONDS-1;
            HDRunInjectedDump(directory,@[@{@"path":@"/fixture/Example",@"output":[directory stringByAppendingPathComponent:@"headers"]}],@"fixture",NO);
            return 99;
        }
        hdCompletionState=HDPrepareRuntimeCompletion(directory,@"fixture",NULL);
        if(hdCompletionState<0)return 74;
        NSString *blocked=nil;
        if([scenario isEqualToString:@"timeout-summary-failure"])blocked=@"summary.json";
        if([scenario isEqualToString:@"timeout-done-failure"])blocked=@"done.json";
        if(blocked && ![fm createDirectoryAtPath:[directory stringByAppendingPathComponent:blocked] withIntermediateDirectories:NO attributes:nil error:nil])return 73;
        NSError *failure=success?nil:HDError(timeout?124:74,timeout?@"注入导出超时":@"头文件写入失败");
        NSArray *results=success?@[@{@"requestedPath":@"/fixture/Example",@"headers":@1,@"files":@[@"Example.h"]}]:nil;
        HDFinishInjectedDump(directory,@"fixture",results,failure,0);
        return 99; // The real finalizer must terminate this subprocess itself.
    }
}
