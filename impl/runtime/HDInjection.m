#import "HDumpRuntime.h"
#import "HDumpFiles.h"
#import "HDInjectionScheduler.h"
#import "HDumpDeadlines.h"
#import <CoreFoundation/CoreFoundation.h>
#import <mach-o/dyld.h>
#import <roothide.h>
#include <unistd.h>
#include <stdlib.h>
#include <string.h>
#include <limits.h>
#include <stdint.h>
#include <math.h>
#include <sys/stat.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <time.h>
#import <dispatch/dispatch.h>

static atomic_bool hdFinished;
static int hdCompletionState=-1;
static char *hdOutputEnvironment,*hdImagesEnvironment,*hdTokenEnvironment;
static BOOL hdContainerEnvironment;
static double hdLaunchDeadline;
static double HDInjectionClock(void){struct timespec t;clock_gettime(CLOCK_MONOTONIC,&t);return t.tv_sec+t.tv_nsec/1e9;}
static void HDFinishInjectedDump(NSString *directory,NSString *nonce,NSArray *results,NSError *error,double completionDeadline) {
    if(atomic_exchange(&hdFinished,true))return;
    NSInteger failureCode=[error.domain isEqualToString:@"HeaderDump"] && error.code>0 && error.code<256?error.code:70;
    // A timeout remains 124 even if its diagnostic cannot be serialized or
    // written. The watchdog reporter calls this finalizer, which exits rather
    // than returning to the watchdog's own _exit(124).
    BOOL timedOut=!results && failureCode==124;
    for(;;){
        // Timer delivery can be delayed. JSON encoding and summary I/O are still
        // inside the same metadata window; expiry must not publish success.
        if(completionDeadline>0 && HDInjectionClock()>=completionDeadline){
            results=nil;timedOut=YES;completionDeadline=0;
            error=HDError(124,[NSString stringWithFormat:@"Injected metadata export exceeded its %d-second time budget; retry with --image.",HD_METADATA_BUDGET_SECONDS]);
            failureCode=124;
        }
        NSDictionary *summary=@{@"ok":results?@YES:@NO,@"token":nonce,@"images":results?:@[],@"error":error.localizedDescription?:@"",@"errorCode":results?@0:@(failureCode)};
        NSError *encodingError=nil;
        NSData *encoded=[NSJSONSerialization dataWithJSONObject:summary options:NSJSONWritingPrettyPrinted|NSJSONWritingSortedKeys error:&encodingError];
        if(!encoded || encoded.length>HD_JSON_SUMMARY_LIMIT){
            // FrontBoard cannot observe this process's exit status. Its fallback
            // summary must retain the timeout too, including the original cause.
            if(timedOut)failureCode=124;
            else{
                error=encodingError?:error?:HDError(65,@"Injected header manifest exceeds the 64 MiB summary limit; retry with --image to export fewer images.");
                failureCode=[error.domain isEqualToString:@"HeaderDump"] && error.code>0 && error.code<256?error.code:70;
            }
            results=nil;summary=@{@"ok":@NO,@"token":nonce,@"images":@[],@"error":error.localizedDescription?:@"Cannot encode injected summary.",@"errorCode":@(failureCode)};
            encoded=[NSJSONSerialization dataWithJSONObject:summary options:NSJSONWritingSortedKeys error:nil];
        }
        if(completionDeadline>0 && HDInjectionClock()>=completionDeadline)continue;
        BOOL wrote=encoded && [encoded writeToFile:[directory stringByAppendingPathComponent:@"summary.json"] options:NSDataWritingAtomic error:nil];
        // Rewrite an expired success summary as failure before publishing done.
        // The failure pass has no success deadline and cannot loop indefinitely.
        if(completionDeadline>0 && HDInjectionClock()>=completionDeadline)continue;
        NSString *done=[directory stringByAppendingPathComponent:@"done.json"];
        if(wrote)wrote=HDWriteJSON(@{@"token":nonce,@"ok":results?@YES:@NO},done,NULL);
        // The marker's own serialization/write can consume the remaining time.
        // Withdraw that marker before replacing the summary with timeout state.
        // Both JSON files remain provisional until the terminal rename below.
        if(completionDeadline>0 && HDInjectionClock()>=completionDeadline){
            if(wrote)unlink(done.fileSystemRepresentation);
            continue;
        }
        // Summary/done stay provisional while pending moves to finishing. A
        // watchdog may claim either source until final completion is published.
        if(timedOut){HDExpireRuntimeCompletion(hdCompletionState);_exit(124);}
        int staged=HDStageRuntimeCompletion(hdCompletionState);
        if(staged)_exit(staged);
        // Bound the remaining receipt I/O independently; neither
        // this queue nor its exit block touches Foundation or the filesystem.
        // The metadata timer may still expire finishing; this backstop covers
        // receipt I/O even for ordinary failures with no active metadata timer.
        dispatch_queue_t receiptDeadline=dispatch_queue_create("com.doimty.headerdump.receipt-deadline",DISPATCH_QUEUE_SERIAL);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,NSEC_PER_SEC),receiptDeadline, ^{_exit(124);});
        // Staging can block or the thread can be descheduled after the previous
        // clock check. Record a post-stage observation before a
        // final complete token can authorize success in the unprivileged reader.
        double checkedAt=HDInjectionClock();
        BOOL checked=HDWriteJSON(@{@"token":nonce,@"deadline":@(completionDeadline),@"checkedAt":@(checkedAt)},[directory stringByAppendingPathComponent:@".terminal/checked.json"],NULL);
        if(completionDeadline>0 && checkedAt>=completionDeadline){HDExpireRuntimeCompletion(hdCompletionState);_exit(124);}
        if(!checked)_exit(74);
        int committed=HDCommitRuntimeCompletion(hdCompletionState);
        _exit(committed?:((wrote && results)?0:70));
    }
}

static void HDRunInjectedDump(NSString *output,id requests,NSString *nonce,BOOL containerOut) {
    NSString *directory=output?HDHostPath(output):nil;
    NSError *error=nil;
    if(!directory.isAbsolutePath || !nonce.length || ![requests isKindOfClass:NSArray.class] || [requests count]==0 || [requests count]>4096 || !HDSetMobileCredentials(&error))_exit(65);
    NSString *base=nil;NSMutableArray *remapped=containerOut?[NSMutableArray array]:nil;
    if(containerOut){
        base=[NSTemporaryDirectory() stringByAppendingPathComponent:[@"hdump-" stringByAppendingString:nonce]];
        directory=HDHostPath([base stringByAppendingPathComponent:@"session"]);
        if(![NSFileManager.defaultManager createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:@{NSFilePosixPermissions:@0700} error:&error])_exit(73);
    }
    NSString *root=[HDRealPath(base?HDHostPath(base):directory.stringByDeletingLastPathComponent) stringByAppendingString:@"/"];
    for(id entry in requests){
        id request=entry;
        if(![request isKindOfClass:NSDictionary.class] || ![request[@"output"] isKindOfClass:NSString.class] || ![request[@"path"] isKindOfClass:NSString.class])_exit(65);
        if(containerOut){
            NSMutableDictionary *copy=[request mutableCopy];copy[@"output"]=[base stringByAppendingPathComponent:[request[@"output"] lastPathComponent]];
            request=copy;[remapped addObject:request];
        }
        if(![HDRealPath(HDHostPath(request[@"output"])) hasPrefix:root])_exit(65);
    }
    if(containerOut)requests=remapped;
    NSArray *plan=[requests copy];NSString *session=[directory copy];
    hdCompletionState=HDPrepareRuntimeCompletion(session,nonce,&error);
    if(hdCompletionState<0)_exit(74);
    // This timer is independent of the metadata queue: a runtime API that never
    // returns must not strand the app. The supervisor remains the final backstop.
    dispatch_queue_t timerQueue=dispatch_queue_create("com.doimty.headerdump.deadline",DISPATCH_QUEUE_SERIAL);
    __block BOOL metadataStarted=NO;
    __block double metadataDeadline=0;
    dispatch_source_t watchdog=HDCreateInjectionWatchdog(timerQueue, ^BOOL{return HDExpireRuntimeCompletion(hdCompletionState);}, ^{
        NSString *message=metadataStarted?[NSString stringWithFormat:@"Injected metadata export exceeded its %d-second time budget; retry with --image.",HD_METADATA_BUDGET_SECONDS]:[NSString stringWithFormat:@"Application did not complete launch within %d seconds.",HD_RUNTIME_LAUNCH_BUDGET_SECONDS];
        HDFinishInjectedDump(session,nonce,nil,HDError(124,message),0);
    });
    if(!watchdog){HDFinishInjectedDump(session,nonce,nil,HDError(71,@"Cannot create injected export deadline monitor."),0);return;}
    // Main-queue scheduling and background request preparation consume the same
    // launch budget. Never grant a fresh 30 s after those operations return.
    double launchDeadline=hdLaunchDeadline,remaining=launchDeadline-HDInjectionClock();
    dispatch_source_set_timer(watchdog,dispatch_time(DISPATCH_TIME_NOW,remaining>0?(int64_t)(remaining*NSEC_PER_SEC):0),DISPATCH_TIME_FOREVER,NSEC_PER_SEC/10);
    dispatch_resume(watchdog);
    if(remaining<=0){HDFinishInjectedDump(session,nonce,nil,HDError(124,[NSString stringWithFormat:@"Application did not complete launch within %d seconds.",HD_RUNTIME_LAUNCH_BUDGET_SECONDS]),0);return;}
    HDAfterInjectionLaunch(^{@autoreleasepool {
        // Serialize timer reconfiguration; no main-thread work is performed.
        // A source's leeway/late delivery must not let a launch that already
        // exceeded its wall-clock budget cancel that expiry and gain another metadata window.
        __block BOOL launchExpired=NO;
        dispatch_sync(timerQueue, ^{
            double now=HDInjectionClock();launchExpired=now>=launchDeadline;
            if(!launchExpired){metadataStarted=YES;metadataDeadline=now+HD_METADATA_BUDGET_SECONDS;dispatch_source_set_timer(watchdog,dispatch_time(DISPATCH_TIME_NOW,(int64_t)HD_METADATA_BUDGET_SECONDS*NSEC_PER_SEC),DISPATCH_TIME_FOREVER,NSEC_PER_SEC/10);}
        });
        if(launchExpired){HDFinishInjectedDump(session,nonce,nil,HDError(124,[NSString stringWithFormat:@"Application did not complete launch within %d seconds.",HD_RUNTIME_LAUNCH_BUDGET_SECONDS]),0);return;}
        double completionDeadline=metadataDeadline,deadline=completionDeadline-HD_METADATA_FINALIZATION_MARGIN_SECONDS;
        NSError *failure=nil;NSArray *summaries=nil;
        @try{summaries=HDDumpLoadedImages(plan,^(NSUInteger done,NSUInteger total,NSString *item){
            HDWriteJSON(@{@"done":@(done),@"total":@(total),@"item":item},[session stringByAppendingPathComponent:@"progress.json"],NULL);
        },^BOOL{return !atomic_load(&hdFinished) && HDInjectionClock()<deadline;},&failure);}
        @catch(NSException *exception){failure=HDError(70,exception.reason);}
        HDFinishInjectedDump(session,nonce,summaries,failure,summaries?completionDeadline:0);
    }});
}

// Runs asynchronously after the constructor returned. Only an explicit
// environment or a fresh request for this bundle activates metadata work.
static void HDPrepareInjectedEntry(void) {
    const char *out=hdOutputEnvironment;
    if(!out){
        CFBundleRef main=CFBundleGetMainBundle();CFStringRef identifier=main?CFBundleGetIdentifier(main):NULL;
        if(!identifier || !CFStringGetLength(identifier))return;
        @autoreleasepool {
            NSString *bundleID=(__bridge NSString *)identifier;
            if(![bundleID.lastPathComponent isEqualToString:bundleID])return;
            NSString *logical=[@(HD_REQUESTS_DIRECTORY) stringByAppendingPathComponent:[bundleID stringByAppendingString:@".json"]];
            const char *resolved=jbroot(logical.fileSystemRepresentation);
            if(!resolved || resolved[0]!='/')return;
            struct stat st;NSTimeInterval now=NSDate.date.timeIntervalSince1970;
            if(lstat(resolved,&st)!=0 || !S_ISREG(st.st_mode) || st.st_uid!=0 || (st.st_mode&0022))return;
            NSTimeInterval fileAge=now-(NSTimeInterval)st.st_mtime;
            if(fileAge<0 || fileAge>=120)return;
            id request=HDReadJSON(@(resolved));
            if(![request isKindOfClass:NSDictionary.class] || ![request[@"created"] isKindOfClass:NSNumber.class])return;
            NSTimeInterval age=now-[request[@"created"] doubleValue];
            if(!isfinite(age) || age<0 || age>=120)return;
            id nonce=request[@"token"],images=request[@"images"];
            if(![nonce isKindOfClass:NSString.class] || ![nonce length] || [nonce length]>128 || ![HDSafeName(nonce) isEqualToString:nonce] || ![images isKindOfClass:NSArray.class] || ![images count] || [images count]>4096)return;
            for(id image in images)if(![image isKindOfClass:NSDictionary.class] || ![image[@"path"] isKindOfClass:NSString.class] || ![image[@"output"] isKindOfClass:NSString.class])return;
            // The session path is informational; sandboxed apps write only into their own tmp.
            HDRunInjectedDump(NSTemporaryDirectory(),images,nonce,YES);
        }
        return;
    }
    const char *images=hdImagesEnvironment,*token=hdTokenEnvironment;
    if(!images || !token)return;
    @autoreleasepool {
        BOOL containerOut=hdContainerEnvironment;
        size_t imageLength=strnlen(images,128*1024+1);
        NSString *output=strnlen(out,PATH_MAX)<PATH_MAX?[NSString stringWithUTF8String:out]:nil;
        NSString *nonce=strnlen(token,129)<=128?[NSString stringWithUTF8String:token]:nil;
        NSData *json=imageLength<=128*1024?[NSData dataWithBytes:images length:imageLength]:nil;
        id requests=json?[NSJSONSerialization JSONObjectWithData:json options:0 error:nil]:nil;
        free(hdOutputEnvironment);free(hdImagesEnvironment);free(hdTokenEnvironment);
        hdOutputEnvironment=NULL;hdImagesEnvironment=NULL;hdTokenEnvironment=NULL;
        HDRunInjectedDump(output,requests,nonce,containerOut);
    }
}

__attribute__((constructor)) static void HDInjectedEntry(void) {
    hdLaunchDeadline=HDInjectionClock()+HD_RUNTIME_LAUNCH_BUDGET_SECONDS;
    // Observe before app main(), but perform no filesystem walk, JSON decoding,
    // class inventory, dlopen or dump on dyld's initializer. A root fallback
    // must still drop credentials before allowing the target's main() to run.
    @autoreleasepool {
        const char *out=getenv("HDUMP_OUT");
        if(out){
            const char *images=getenv("HDUMP_IMAGES"),*token=getenv("HDUMP_TOKEN"),*container=getenv("HDUMP_CONTAINER_OUT");
            if(!images || !token || strnlen(out,PATH_MAX)>=PATH_MAX || strnlen(images,128*1024+1)>128*1024 || strnlen(token,129)>128)_exit(65);
            hdOutputEnvironment=strdup(out);hdImagesEnvironment=strdup(images);hdTokenEnvironment=strdup(token);
            hdContainerEnvironment=container && strcmp(container,"1")==0;
            unsetenv("HDUMP_OUT");unsetenv("HDUMP_IMAGES");unsetenv("HDUMP_TOKEN");unsetenv("HDUMP_CONTAINER_OUT");
            if(!hdOutputEnvironment || !hdImagesEnvironment || !hdTokenEnvironment)_exit(71);
            if(!HDSetMobileCredentials(NULL))_exit(77);
        }
        // FrontBoard supplies only DYLD_INSERT_LIBRARIES; its request is read
        // from a file. Clear this in both launch paths before the target can
        // spawn a helper that would otherwise inherit our runtime injection.
        unsetenv("DYLD_INSERT_LIBRARIES");
        CFBundleRef main=CFBundleGetMainBundle();CFURLRef bundle=main?CFBundleCopyBundleURL(main):NULL;
        BOOL application=NO;
        if(bundle){CFStringRef extension=CFURLCopyPathExtension(bundle);application=extension && CFStringCompare(extension,CFSTR("app"),kCFCompareCaseInsensitive)==kCFCompareEqualTo;if(extension)CFRelease(extension);CFRelease(bundle);}
        HDObserveInjectionLaunch(application);
        // An async global block can start before this initializer returns and
        // race other dyld initializers' Foundation class initialization. The
        // injected launch runs on main: return through its queue first, then
        // perform JSON/path preparation on the background queue.
        dispatch_async(dispatch_get_main_queue(), ^{
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0), ^{@autoreleasepool {HDPrepareInjectedEntry();}});
        });
    }
}
