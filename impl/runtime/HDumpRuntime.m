#import "HDumpRuntime.h"
#import "HDumpDeadlines.h"
#import "HDHeaderGenerator.h"
#import "HDumpFiles.h"
#import <mach-o/dyld.h>
#include <dlfcn.h>
#import <objc/runtime.h>

// Some private frameworks assert in +load that they are only loaded by their owner
// (e.g. SpringBoardUI: "This process should not be linking or loading ..."). While we
// dlopen a target only to read its ObjC metadata, log such assertions instead of raising.
@interface HDLenientAssertionHandler : NSAssertionHandler
@end
@implementation HDLenientAssertionHandler
- (void)handleFailureInMethod:(SEL)selector object:(id)object file:(NSString *)fileName lineNumber:(NSInteger)line description:(NSString *)format,... {
    fprintf(stderr,"hdump: ignored assertion in %s %s (%s:%ld)\n",object?class_getName(object_getClass(object)):"?",sel_getName(selector),fileName.lastPathComponent.UTF8String?:"?",(long)line);
}
- (void)handleFailureInFunction:(NSString *)functionName file:(NSString *)fileName lineNumber:(NSInteger)line description:(NSString *)format,... {
    fprintf(stderr,"hdump: ignored assertion in %s (%s:%ld)\n",functionName.UTF8String?:"?",fileName.lastPathComponent.UTF8String?:"?",(long)line);
}
@end
static void *HDOpenLenient(const char *path,NSString **diagnostic) {
    NSMutableDictionary *thread=NSThread.currentThread.threadDictionary;id previous=thread[NSAssertionHandlerKey];
    thread[NSAssertionHandlerKey]=[HDLenientAssertionHandler new];
    void *handle=NULL;
    @try{
        dlerror();handle=dlopen(path,RTLD_NOW|RTLD_LOCAL);
        // Capture this attempt before restoring the assertion handler or
        // performing another load, either of which may replace dyld's error.
        if(!handle && diagnostic){const char *why=dlerror();*diagnostic=why?@(why):@"dlopen failed";}
    }
    @finally{if(previous)thread[NSAssertionHandlerKey]=previous;else [thread removeObjectForKey:NSAssertionHandlerKey];}
    return handle;
}
static BOOL HDLoadedImage(NSString *requested,NSString **loaded,BOOL (^shouldContinue)(void),NSError **error) {
    // dlopen's handle can identify the actual shared-cache path after load.
    *loaded=nil;
    NSString *resolved=HDRealPath(requested);
    for(uint32_t i=0;i<_dyld_image_count();i++){
        if(shouldContinue && !shouldContinue()){if(error)*error=HDError(124,[NSString stringWithFormat:@"Injected metadata export exceeded its %d-second time budget; retry with --image.",HD_METADATA_BUDGET_SECONDS]);return NO;}
        const char *s=_dyld_get_image_name(i);if(!s)continue;NSString *p=@(s);
        if([p isEqualToString:requested] || [HDRealPath(p) isEqualToString:resolved]){*loaded=p;return YES;}
    }
    return YES;
}
static NSDictionary *HDDumpRequestedImage(NSDictionary *request,HDProgress progress,NSUInteger done,NSUInteger total,BOOL loadedOnly,BOOL (^shouldContinue)(void),NSError **error) {
    NSString *path=request[@"path"],*directory=request[@"output"];
    if(![path isKindOfClass:NSString.class] || !path.length || ![directory isKindOfClass:NSString.class] || !directory.isAbsolutePath){if(error)*error=HDError(65,@"Invalid image request.");return nil;}
    if(progress)progress(done,total,path.lastPathComponent);
    NSString *loaded=nil;if(!HDLoadedImage(path,&loaded,shouldContinue,error))return nil;
    if(!loaded && loadedOnly){if(error)*error=HDError(69,[NSString stringWithFormat:@"Image is not loaded after application launch: %@. Use --mode ipsw for on-disk images.",path]);return nil;}
    if(!loaded){
        // Shared-cache install names are rootfs names; on-disk jb images need the host view.
        NSString *first=nil,*fallback=nil,*host=HDHostPath(path);
        void *handle=HDOpenLenient(path.fileSystemRepresentation,&first);
        if(!handle && ![host isEqualToString:path])handle=HDOpenLenient(host.fileSystemRepresentation,&fallback);
        if(!handle){
            NSString *reason=fallback?[NSString stringWithFormat:@"%@; host path %@: %@",first,host,fallback]:first;
            if(error)*error=HDError(69,[NSString stringWithFormat:@"Cannot load %@: %@",path,reason]);return nil;
        }
        // Deliberately retain handles until process exit: metadata must remain mapped.
        if(!HDLoadedImage(path,&loaded,shouldContinue,error))return nil;
        if(!loaded){if(error)*error=HDError(69,[NSString stringWithFormat:@"Loaded image not registered with dyld: %@",path]);return nil;}
    }
    NSDictionary *result=HDGenerateHeadersControlled(loaded,HDHostPath(directory),shouldContinue,error);if(!result)return nil;
    NSMutableDictionary *summary=[result mutableCopy];summary[@"requestedPath"]=path;return summary;
}
static NSArray<NSDictionary *> *HDDumpRequestedImages(NSArray<NSDictionary *> *requests,HDProgress progress,BOOL loadedOnly,BOOL (^shouldContinue)(void),NSError **error) {
    if(![requests isKindOfClass:NSArray.class] || !requests.count || requests.count>4096){if(error)*error=HDError(65,@"Expected 1–4096 image requests.");return nil;}
    NSMutableArray *results=[NSMutableArray array];
    for(id entry in requests){
        if(shouldContinue && !shouldContinue()){if(error)*error=HDError(124,[NSString stringWithFormat:@"Injected metadata export exceeded its %d-second time budget; retry with --image.",HD_METADATA_BUDGET_SECONDS]);return nil;}
        if(![entry isKindOfClass:NSDictionary.class]){if(error)*error=HDError(65,@"Invalid image request object.");return nil;}
        NSDictionary *request=entry;
        // NSError ** is autoreleasing. Preserve helper writeback in strong
        // locals before draining the per-image pool, then publish it outside.
        NSError *failure=nil;NSDictionary *summary=nil;
        @autoreleasepool {
            summary=HDDumpRequestedImage(request,progress,results.count,requests.count,loadedOnly,shouldContinue,&failure);
        }
        if(!summary){if(error)*error=failure;return nil;}
        [results addObject:summary];if(progress)progress(results.count,requests.count,[request[@"path"] lastPathComponent]);
    }
    // The final progress callback can write to disk after the generator's last
    // checkpoint. Keep that I/O inside the same cooperative session budget.
    if(shouldContinue && !shouldContinue()){if(error)*error=HDError(124,[NSString stringWithFormat:@"Injected metadata export exceeded its %d-second time budget; retry with --image.",HD_METADATA_BUDGET_SECONDS]);return nil;}
    return results;
}
NSArray<NSDictionary *> *HDDumpImages(NSArray<NSDictionary *> *requests,HDProgress progress,NSError **error) {
    return HDDumpRequestedImages(requests,progress,NO,nil,error);
}
NSArray<NSDictionary *> *HDDumpLoadedImages(NSArray<NSDictionary *> *requests,HDProgress progress,BOOL (^shouldContinue)(void),NSError **error) {
    return HDDumpRequestedImages(requests,progress,YES,shouldContinue,error);
}
