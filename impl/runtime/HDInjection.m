#import "HDumpRuntime.h"
#import "HDumpFiles.h"
#import <CoreFoundation/CoreFoundation.h>
#import <mach-o/dyld.h>
#import <roothide.h>
#include <unistd.h>
#include <stdlib.h>
#include <string.h>
#include <limits.h>
#include <math.h>
#include <sys/stat.h>

static void HDRunInjectedDump(NSString *output,id requests,NSString *nonce,BOOL containerOut) {
    NSString *directory=output?HDHostPath(output):nil;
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
    NSInteger failureCode=[error.domain isEqualToString:@"HeaderDump"] && error.code>0 && error.code<256?error.code:70;
    NSDictionary *summary=@{@"ok":@(results!=nil),@"token":nonce,@"images":results?:@[],@"error":error.localizedDescription?:@"",@"errorCode":results?@0:@(failureCode)};
    NSData *encoded=[NSJSONSerialization dataWithJSONObject:summary options:NSJSONWritingPrettyPrinted|NSJSONWritingSortedKeys error:&error];
    if(!encoded || encoded.length>HD_JSON_SUMMARY_LIMIT){
        error=error?:HDError(65,@"Injected header manifest exceeds the 64 MiB summary limit; retry with --image to export fewer images.");
        failureCode=[error.domain isEqualToString:@"HeaderDump"] && error.code>0 && error.code<256?error.code:70;
        results=nil;summary=@{@"ok":@NO,@"token":nonce,@"images":@[],@"error":error.localizedDescription?:@"Cannot encode injected summary.",@"errorCode":@(failureCode)};
        encoded=[NSJSONSerialization dataWithJSONObject:summary options:NSJSONWritingSortedKeys error:nil];
    }
    BOOL wrote=encoded && [encoded writeToFile:[directory stringByAppendingPathComponent:@"summary.json"] options:NSDataWritingAtomic error:nil];
    if(wrote)wrote=HDWriteJSON(@{@"token":nonce,@"ok":@(results!=nil)},[directory stringByAppendingPathComponent:@"done.json"],NULL);
    // Keep the failure transport at 70 so the worker reads the validated marker
    // for its detailed errorCode. Avoid target atexit handlers after atomic I/O.
    _exit(wrote && results?0:70);
}

// Only an explicit environment or a fresh request for this bundle activates the library.
__attribute__((constructor)) static void HDInjectedEntry(void) {
    const char *out=getenv("HDUMP_OUT");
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
    const char *images=getenv("HDUMP_IMAGES"),*token=getenv("HDUMP_TOKEN"),*container=getenv("HDUMP_CONTAINER_OUT");
    if(!images || !token)return;
    @autoreleasepool {
        BOOL containerOut=container && strcmp(container,"1")==0;
        size_t imageLength=strnlen(images,128*1024+1);
        NSString *output=strnlen(out,PATH_MAX)<PATH_MAX?[NSString stringWithUTF8String:out]:nil;
        NSString *nonce=strnlen(token,129)<=128?[NSString stringWithUTF8String:token]:nil;
        NSData *json=imageLength<=128*1024?[NSData dataWithBytes:images length:imageLength]:nil;
        id requests=json?[NSJSONSerialization JSONObjectWithData:json options:0 error:nil]:nil;
        unsetenv("DYLD_INSERT_LIBRARIES");unsetenv("HDUMP_OUT");unsetenv("HDUMP_IMAGES");unsetenv("HDUMP_TOKEN");
        if(containerOut)unsetenv("HDUMP_CONTAINER_OUT");
        HDRunInjectedDump(output,requests,nonce,containerOut);
    }
}
