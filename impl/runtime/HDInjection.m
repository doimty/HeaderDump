#import "HDumpRuntime.h"
#import "HDumpFiles.h"
#import <mach-o/dyld.h>
#include <unistd.h>
#include <stdlib.h>
#include <string.h>
#include <limits.h>

// Only explicit hdump launches activate this library. Linking it for inspection is inert.
__attribute__((constructor)) static void HDInjectedEntry(void) {
    const char *out=getenv("HDUMP_OUT"),*images=getenv("HDUMP_IMAGES"),*token=getenv("HDUMP_TOKEN");
    if(!out || !images || !token)return;
    @autoreleasepool {
        size_t imageLength=strnlen(images,128*1024+1);
        NSString *output=strnlen(out,PATH_MAX)<PATH_MAX?[NSString stringWithUTF8String:out]:nil;
        NSString *directory=output?HDHostPath(output):nil,*nonce=strnlen(token,129)<=128?[NSString stringWithUTF8String:token]:nil;
        NSData *json=imageLength<=128*1024?[NSData dataWithBytes:images length:imageLength]:nil;
        id requests=json?[NSJSONSerialization JSONObjectWithData:json options:0 error:nil]:nil;
        unsetenv("DYLD_INSERT_LIBRARIES");unsetenv("HDUMP_OUT");unsetenv("HDUMP_IMAGES");unsetenv("HDUMP_TOKEN");
        NSError *error=nil;NSArray *results=nil;
        if(!directory.isAbsolutePath || !nonce.length || ![requests isKindOfClass:NSArray.class] || [requests count]==0 || [requests count]>4096 || !HDSetMobileCredentials(&error))_exit(65);
        NSString *root=[HDRealPath(directory.stringByDeletingLastPathComponent) stringByAppendingString:@"/"];
        for(id request in requests){
            if(![request isKindOfClass:NSDictionary.class] || ![request[@"output"] isKindOfClass:NSString.class] || ![request[@"path"] isKindOfClass:NSString.class] || ![HDRealPath(HDHostPath(request[@"output"])) hasPrefix:root])_exit(65);
        }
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
