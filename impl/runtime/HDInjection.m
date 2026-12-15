#import "HDumpRuntime.h"
#import "HDumpFiles.h"
#import <mach-o/dyld.h>
#include <unistd.h>
#include <stdlib.h>

// Only explicit hdump launches activate this library. Linking it for inspection is inert.
__attribute__((constructor)) static void HDInjectedEntry(void) {
    const char *out=getenv("HDUMP_OUT"),*images=getenv("HDUMP_IMAGES"),*token=getenv("HDUMP_TOKEN");
    if(!out || !images || !token)return;
    @autoreleasepool {
        NSString *directory=HDHostPath([NSString stringWithUTF8String:out]),*nonce=[NSString stringWithUTF8String:token];
        NSData *json=[NSData dataWithBytes:images length:strnlen(images,1024*1024)];
        id requests=[NSJSONSerialization JSONObjectWithData:json options:0 error:nil];
        unsetenv("DYLD_INSERT_LIBRARIES");unsetenv("HDUMP_OUT");unsetenv("HDUMP_IMAGES");unsetenv("HDUMP_TOKEN");
        NSError *error=nil;NSArray *results=nil;
        if(!directory.isAbsolutePath || !nonce.length || ![requests isKindOfClass:NSArray.class] || [requests count]==0 || [requests count]>4096 || !HDSetMobileCredentials(&error))_exit(65);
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
