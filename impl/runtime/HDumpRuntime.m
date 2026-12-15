#import "HDumpRuntime.h"
#import "HDHeaderGenerator.h"
#import "HDumpFiles.h"
#import <mach-o/dyld.h>
#include <dlfcn.h>

static NSString *HDLoadedImage(NSString *requested) {
    // dlopen's handle can identify the actual shared-cache path after load.
    for(uint32_t i=0;i<_dyld_image_count();i++){
        const char *s=_dyld_get_image_name(i);if(!s)continue;NSString *p=@(s);
        if([p isEqualToString:requested] || [HDRealPath(p) isEqualToString:HDRealPath(requested)])return p;
    }
    return nil;
}
NSArray<NSDictionary *> *HDDumpImages(NSArray<NSDictionary *> *requests,HDProgress progress,NSError **error) {
    if(![requests isKindOfClass:NSArray.class] || !requests.count || requests.count>4096){if(error)*error=HDError(65,@"Expected 1–4096 image requests.");return nil;}
    NSMutableArray *results=[NSMutableArray array];
    for(id entry in requests){
        if(![entry isKindOfClass:NSDictionary.class]){if(error)*error=HDError(65,@"Invalid image request object.");return nil;}
        NSDictionary *request=entry;
        @autoreleasepool {
            NSString *path=request[@"path"],*directory=request[@"output"];
            if(![path isKindOfClass:NSString.class] || !path.length || ![directory isKindOfClass:NSString.class] || !directory.isAbsolutePath){if(error)*error=HDError(65,@"Invalid image request.");return nil;}
            if(progress)progress(results.count,requests.count,path.lastPathComponent);
            NSString *loaded=HDLoadedImage(path);
            if(!loaded){
                // Shared-cache install names are rootfs names; on-disk jb images need the host view.
                void *handle=dlopen(path.fileSystemRepresentation,RTLD_NOW|RTLD_LOCAL);
                if(!handle){const char *why=dlerror();NSString *first=why?@(why):@"dlopen failed";handle=dlopen(HDHostPath(path).fileSystemRepresentation,RTLD_NOW|RTLD_LOCAL);if(!handle){if(error)*error=HDError(69,[NSString stringWithFormat:@"Cannot load %@: %@",path,first]);return nil;}}
                // Deliberately retain handles until process exit: metadata must remain mapped.
                loaded=HDLoadedImage(path);
                if(!loaded){if(error)*error=HDError(69,[NSString stringWithFormat:@"Loaded image not registered with dyld: %@",path]);return nil;}
            }
            NSDictionary *result=HDGenerateHeaders(loaded,HDHostPath(directory),error);if(!result)return nil;
            [results addObject:result];if(progress)progress(results.count,requests.count,path.lastPathComponent);
        }
    }
    return results;
}
