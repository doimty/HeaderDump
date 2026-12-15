#import "HDumpStatic.h"
#import "HDumpFiles.h"
#import "HDumpModel.h"
#import "HDumpProcess.h"
#include <unistd.h>

NSString *HDLocateIPSW(NSString *searchPath) {
    NSString *bundled=HDJBPath("/usr/libexec/hdump/ipsw");
    if(bundled && access(bundled.fileSystemRepresentation,X_OK)==0)return bundled;
    for(NSString *entry in [searchPath componentsSeparatedByString:@":"]){
        // Resolve PATH only in the permanently unprivileged worker; ignore relative components.
        if(!entry.isAbsolutePath)continue;NSString *path=[entry stringByAppendingPathComponent:@"ipsw"];
        if(access(path.fileSystemRepresentation,X_OK)==0)return path;
        path=HDHostPath(path);if(access(path.fileSystemRepresentation,X_OK)==0)return path;
    }return nil;
}
BOOL HDStaticDump(NSString *tool,NSArray<NSDictionary *> *requests,NSString *cache,NSError **error) {
    NSUInteger done=0;
    for(NSDictionary *request in requests){
        NSString *path=request[@"path"],*output=HDHostPath(request[@"output"]);
        HDSetProgress(done,requests.count,path.lastPathComponent);
        if(!cache){uint32_t crypt=0;if(!HDInspectMachO(path,NULL,&crypt,error))return NO;if(crypt){if(error)*error=HDError(65,[NSString stringWithFormat:@"%@ is encrypted (cryptid=%u). Use --mode runtime.",path,crypt]);return NO;}}
        NSMutableArray *args=[NSMutableArray arrayWithObject:@"class-dump"];
        [args addObject:cache?HDHostPath(cache):HDHostPath(path)];
        if(cache)[args addObject:path.lastPathComponent];
        // The build script validates these flags against the pinned source before packaging.
        [args addObjectsFromArray:@[@"--headers",@"--output",output]];
        NSArray *env=@[@"PATH=/usr/bin:/bin",@"HOME=/var/mobile",@"USER=mobile",@"LOGNAME=mobile",@"TERM=dumb",@"NO_COLOR=1"];
        if(HDRunTool(tool,args,env,300,error)!=0)return NO;
        NSDirectoryEnumerator *walk=[NSFileManager.defaultManager enumeratorAtPath:output];BOOL found=NO;
        for(NSString *file in walk)if([file.pathExtension isEqualToString:@"h"]){found=YES;break;}
        if(!found){if(error)*error=HDError(65,@"ipsw succeeded but generated no headers. Check its class-dump flag compatibility.");return NO;}
        HDSetProgress(++done,requests.count,path.lastPathComponent);
    }return YES;
}
