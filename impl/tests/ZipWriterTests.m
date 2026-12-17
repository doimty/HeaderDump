#import <Foundation/Foundation.h>
#import "HDumpFiles.h"
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <sys/stat.h>
#include <unistd.h>

static NSUInteger failures;
static void Check(BOOL ok,NSString *message) {
    if(!ok){fprintf(stderr,"FAIL %s\n",message.UTF8String);failures++;}
}
static NSString *Directory(NSString *root,NSString *name) {
    NSString *path=[root stringByAppendingPathComponent:name];
    Check([NSFileManager.defaultManager createDirectoryAtPath:path withIntermediateDirectories:YES attributes:nil error:nil],@"Create ZIP fixture directory");
    return path;
}
static void CheckNoArchive(NSString *directory) {
    NSString *archive=[directory stringByAppendingString:@".zip"];
    Check(![NSFileManager.defaultManager fileExistsAtPath:archive],@"Failed ZIP is not published");
    NSString *prefix=[archive.lastPathComponent stringByAppendingString:@"."];
    for(NSString *leaf in [NSFileManager.defaultManager contentsOfDirectoryAtPath:archive.stringByDeletingLastPathComponent error:nil])
        Check(!([leaf hasPrefix:prefix] && [leaf hasSuffix:@".tmp"]),@"Failed ZIP removes temporary files");
}
int main(int argc,const char *argv[]) {
    @autoreleasepool {
        if(argc!=2)return 64;
        NSString *root=@(argv[1]);
        NSString *valid=Directory(root,@"应用 Export");
        Directory(valid,@"Nested");
        Directory(valid,@"空目录/内层");
        Check([@"// 中文 header\n@interface Example : NSObject\n@end\n" writeToFile:[valid stringByAppendingPathComponent:@"Nested/示例.h"] atomically:YES encoding:NSUTF8StringEncoding error:nil],@"Write Unicode header");
        Check([[NSData data] writeToFile:[valid stringByAppendingPathComponent:@"Empty.h"] atomically:YES],@"Write empty file");
        NSMutableData *large=[NSMutableData dataWithLength:2*65536+7];
        for(NSUInteger i=0;i<large.length;i++)((uint8_t *)large.mutableBytes)[i]=(uint8_t)(i%251);
        Check([large writeToFile:[valid stringByAppendingPathComponent:@"Large.h"] atomically:YES],@"Write multiple read chunks");
        NSError *error=nil;NSString *archive=nil;
        Check(HDWriteZipForDirectory(valid,&archive,nil,&error) && archive.length,@"Publish valid ZIP");
        NSData *original=[NSData dataWithContentsOfFile:archive];
        error=nil;
        Check(!HDWriteZipForDirectory(valid,&archive,nil,&error) && error.code==74 && !archive,@"Existing archive is not overwritten");
        Check([[NSData dataWithContentsOfFile:[valid stringByAppendingString:@".zip"]] isEqualToData:original],@"Original archive bytes retained");

        NSString *empty=Directory(root,@"Empty Directory");
        Check(HDWriteZipForDirectory(empty,NULL,nil,NULL),@"Empty directory makes valid ZIP");
        NSString *missing=[root stringByAppendingPathComponent:@"Missing"];error=nil;
        Check(!HDWriteZipForDirectory(missing,NULL,nil,&error) && error.code==74,@"Missing directory fails");CheckNoArchive(missing);
        NSString *links=Directory(root,@"Links");
        Check(symlink(valid.fileSystemRepresentation,[links stringByAppendingPathComponent:@"LinkedDirectory"].fileSystemRepresentation)==0,@"Create symlink fixture");error=nil;
        Check(!HDWriteZipForDirectory(links,NULL,nil,&error) && error.code==74,@"Reject symlink input");CheckNoArchive(links);
        NSString *special=Directory(root,@"Special");
        Check(mkfifo([special stringByAppendingPathComponent:@"Pipe"].fileSystemRepresentation,0600)==0,@"Create FIFO fixture");error=nil;
        Check(!HDWriteZipForDirectory(special,NULL,nil,&error) && error.code==74,@"Reject FIFO without blocking");CheckNoArchive(special);

        NSString *growing=Directory(root,@"Growing");
        NSString *growingFile=[growing stringByAppendingPathComponent:@"Changing.h"];
        Check([large writeToFile:growingFile atomically:YES],@"Write growing input");
        int append=open(growingFile.fileSystemRepresentation,O_WRONLY|O_APPEND);
        Check(append>=0,@"Open append fixture");
        __block NSUInteger growthChecks=0;error=nil;
        BOOL grew=HDWriteZipForDirectory(growing,NULL,^BOOL{
            // Append faster than the reader can consume, with a cancellation cap
            // so a regressed EOF-following loop cannot stall the CI fixture.
            if(++growthChecks>=16)return YES;
            const uint8_t *bytes=large.bytes;NSUInteger remaining=large.length;
            while(append>=0 && remaining){
                ssize_t count=write(append,bytes,remaining);
                if(count<0 && errno==EINTR)continue;
                if(count<=0){Check(NO,@"Grow archive input");break;}
                bytes+=count;remaining-=(NSUInteger)count;
            }
            return NO;
        },&error);
        if(append>=0)close(append);
        Check(!grew && error.code==74 && growthChecks<16,@"Growing input fails before cancellation instead of following appended bytes");CheckNoArchive(growing);

        NSString *cancelled=Directory(root,@"Cancelled");
        NSString *header=[cancelled stringByAppendingPathComponent:@"Large.h"];
        Check([large writeToFile:header atomically:YES],@"Write cancellable input");
        __block NSUInteger calls=0;error=nil;
        Check(!HDWriteZipForDirectory(cancelled,NULL,^BOOL{return ++calls>=4;},&error) && error.code==143,@"Cancel during file copy");
        Check([[NSData dataWithContentsOfFile:header] isEqualToData:large],@"Cancellation retains generated headers");CheckNoArchive(cancelled);
        NSString *cancelEmpty=Directory(root,@"Cancel Empty");calls=0;error=nil;
        Check(!HDWriteZipForDirectory(cancelEmpty,NULL,^BOOL{return ++calls>=2;},&error) && error.code==143,@"Cancel before empty archive publication");CheckNoArchive(cancelEmpty);
        NSString *cancelFinal=Directory(root,@"Cancel Final");calls=0;error=nil;
        Check(!HDWriteZipForDirectory(cancelFinal,NULL,^BOOL{return ++calls>=4;},&error) && error.code==143,@"Cancel after writing final ZIP record");CheckNoArchive(cancelFinal);
        NSString *cancelDirectory=Directory(root,@"Cancel Directory");Directory(cancelDirectory,@"空目录");calls=0;error=nil;
        Check(!HDWriteZipForDirectory(cancelDirectory,NULL,^BOOL{return ++calls>=2;},&error) && error.code==143,@"Cancel while enumerating directory entries");CheckNoArchive(cancelDirectory);
        NSString *cancelEarly=Directory(root,@"Cancel Early");error=nil;
        Check(!HDWriteZipForDirectory(cancelEarly,NULL,^BOOL{return YES;},&error) && error.code==143,@"Cancel before creating archive");CheckNoArchive(cancelEarly);
        fprintf(stderr,"ZIP writer: %s (%lu failures)\n",failures?"FAILED":"passed",(unsigned long)failures);
        return failures?1:0;
    }
}
