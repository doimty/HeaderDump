#import "HDumpRuntime.h"
#import "HDumpFiles.h"
#import <mach-o/dyld.h>
#include <unistd.h>
#include <stdlib.h>
#include <string.h>
#include <limits.h>

// Only explicit hdump launches activate this library. Linking it for inspection is inert.
__attribute__((constructor)) static void HDInjectedEntry(void) {
    const char *out=getenv("HDUMP_OUT"),*images=getenv("HDUMP_IMAGES"),*token=getenv("HDUMP_TOKEN"),*container=getenv("HDUMP_CONTAINER_OUT");
    if(!out || !images || !token)return;
    @autoreleasepool {
        BOOL containerOut=container && strcmp(container,"1")==0;
        size_t imageLength=strnlen(images,128*1024+1);
        NSString *output=strnlen(out,PATH_MAX)<PATH_MAX?[NSString stringWithUTF8String:out]:nil;
        NSString *directory=output?HDHostPath(output):nil,*nonce=strnlen(token,129)<=128?[NSString stringWithUTF8String:token]:nil;
        NSData *json=imageLength<=128*1024?[NSData dataWithBytes:images length:imageLength]:nil;
        id requests=json?[NSJSONSerialization JSONObjectWithData:json options:0 error:nil]:nil;
        unsetenv("DYLD_INSERT_LIBRARIES");unsetenv("HDUMP_OUT");unsetenv("HDUMP_IMAGES");unsetenv("HDUMP_TOKEN");
        if(containerOut)unsetenv("HDUMP_CONTAINER_OUT");
        NSError *error=nil;NSArray *results=nil;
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
        // dyld maps the main image before dependent initializers. Check it explicitly; never run app main().
        const char *mainImage=_dyld_get_image_name(0);
        if(!mainImage || !*mainImage)error=HDError(69,@"dyld has not registered the main executable.");
        if(!error){@try{results=HDDumpImages(requests,^(NSUInteger done,NSUInteger total,NSString *item){
            HDWriteJSON(@{@"done":@(done),@"total":@(total),@"item":item},[directory stringByAppendingPathComponent:@"progress.json"],NULL);
        },&error);}@catch(NSException *exception){error=HDError(70,exception.reason);}}
        NSDictionary *summary=@{@"ok":@(results!=nil),@"token":nonce,@"images":results?:@[],@"error":error.localizedDescription?:@""};
        BOOL wrote=HDWriteJSON(summary,[directory stringByAppendingPathComponent:@"summary.json"],NULL);
        if(wrote)wrote=HDWriteJSON(@{@"token":nonce,@"ok":@(results!=nil)},[directory stringByAppendingPathComponent:@"done.json"],NULL);
        // Avoid atexit handlers in the target. All Foundation output has already been closed atomically.
        _exit(wrote && results?0:70);
    }
}
