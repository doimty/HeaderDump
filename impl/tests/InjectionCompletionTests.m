#import <Foundation/Foundation.h>
#import "HDumpFiles.h"
#include <stdatomic.h>
#include <stdbool.h>
#include <string.h>
#include <unistd.h>

// CI extracts the exact production finalizer into this include. The constructor,
// request preparation and target metadata code are never linked or run here.
static atomic_bool hdFinished;
#include "HDInjectionCompletion.inc"

int main(int argc,const char *argv[]){
    @autoreleasepool {
        if(argc!=3)return 64;
        NSString *scenario=@(argv[1]),*directory=@(argv[2]);
        BOOL timeout=[scenario hasPrefix:@"timeout"],success=[scenario isEqualToString:@"success"];
        if(!timeout && !success && ![scenario isEqualToString:@"failure"])return 64;
        NSFileManager *fm=NSFileManager.defaultManager;
        if(![fm createDirectoryAtPath:directory withIntermediateDirectories:NO attributes:nil error:nil])return 73;
        NSString *blocked=nil;
        if([scenario isEqualToString:@"timeout-summary-failure"])blocked=@"summary.json";
        if([scenario isEqualToString:@"timeout-done-failure"])blocked=@"done.json";
        if(blocked && ![fm createDirectoryAtPath:[directory stringByAppendingPathComponent:blocked] withIntermediateDirectories:NO attributes:nil error:nil])return 73;
        NSError *failure=success?nil:HDError(timeout?124:74,timeout?@"注入导出超时":@"头文件写入失败");
        NSArray *results=success?@[@{@"requestedPath":@"/fixture/Example",@"headers":@1,@"files":@[@"Example.h"]}]:nil;
        HDFinishInjectedDump(directory,@"fixture",results,failure);
        return 99; // The real finalizer must terminate this subprocess itself.
    }
}
