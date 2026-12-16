#import <Foundation/Foundation.h>
#import "HDumpFiles.h"
#include <fcntl.h>
#include <stdio.h>
#include <sys/stat.h>
#include <unistd.h>

static NSUInteger failures;
static void Check(BOOL ok,NSString *message){if(!ok){fprintf(stderr,"FAIL %s\n",message.UTF8String);failures++;}}
int main(int argc,const char *argv[]){
    @autoreleasepool {
        if(argc!=2)return 64;
        Check([HDProtocolText(@"中文😀\nERR forged\t\u2028\u2029") isEqualToString:@"中文😀 ERR forged   "],@"Protocol text preserves Unicode and flattens line/control characters");
        NSString *prefix=[@"x" stringByPaddingToLength:4095 withString:@"x" startingAtIndex:0];
        NSString *cut=HDProtocolText([prefix stringByAppendingString:@"😀tail"]);
        Check([cut isEqualToString:prefix] && cut.UTF8String!=NULL,@"Protocol limit cannot split an emoji surrogate pair");
        NSString *exact=[[@"x" stringByPaddingToLength:4094 withString:@"x" startingAtIndex:0] stringByAppendingString:@"😀"];
        Check([HDProtocolText([exact stringByAppendingString:@"tail"]) isEqualToString:exact],@"Complete emoji at the protocol bound remains present");
        unichar malformed[]={'a',0xd800,'b',0xdc00};
        Check([HDProtocolText([NSString stringWithCharacters:malformed length:4]) isEqualToString:@"a\ufffdb\ufffd"],@"Unpaired surrogate metadata has a valid UTF-8 replacement");
        NSString *root=@(argv[1]);
        Check([NSFileManager.defaultManager createDirectoryAtPath:root withIntermediateDirectories:NO attributes:nil error:nil],@"Create JSON fixtures");
        NSString *path=[root stringByAppendingPathComponent:@"summary.json"];NSError *error=nil;
        NSDictionary *small=@{@"ok":@YES,@"token":@"fixture",@"images":@[]};
        Check(HDWriteJSON(small,path,&error),@"Write small JSON");
        Check([HDReadJSONWithLimit(path,1024*1024,&error) isEqual:small],@"Read small JSON within marker bound");
        NSMutableString *payload=[NSMutableString stringWithCapacity:9*1024*1024];
        for(NSUInteger i=0;i<9*1024;i++)[payload appendString:[@"x" stringByPaddingToLength:1024 withString:@"x" startingAtIndex:0]];
        Check(HDWriteJSON(@{@"payload":payload},path,&error),@"Write summary larger than progress bound");
        Check(HDReadJSON(path)==nil,@"Default 8 MiB reader remains bounded");
        NSDictionary *large=HDReadJSONWithLimit(path,HD_JSON_SUMMARY_LIMIT,&error);
        Check([large[@"payload"] isEqualToString:payload],@"Summary reader accepts bounded large manifest");

        int descriptor=open(path.fileSystemRepresentation,O_WRONLY|O_TRUNC);
        Check(descriptor>=0 && ftruncate(descriptor,(off_t)HD_JSON_SUMMARY_LIMIT+1)==0,@"Create sparse oversized JSON");
        if(descriptor>=0)close(descriptor);error=nil;
        Check(!HDReadJSONWithLimit(path,HD_JSON_SUMMARY_LIMIT,&error) && error.code==65 && [error.localizedDescription containsString:@"64 MiB"],@"Reject oversized manifest with concrete limit error");
        Check([@"{\"images\":[" writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil],@"Write truncated JSON");error=nil;
        Check(!HDReadJSONWithLimit(path,1024*1024,&error) && error!=nil,@"Truncated JSON reports parse error");
        NSString *link=[root stringByAppendingPathComponent:@"link.json"];
        Check(symlink(path.fileSystemRepresentation,link.fileSystemRepresentation)==0,@"Create JSON symlink");error=nil;
        Check(!HDReadJSONWithLimit(link,1024*1024,&error) && error.code==74,@"Reject final JSON symlink");
        NSString *fifo=[root stringByAppendingPathComponent:@"pipe.json"];
        Check(mkfifo(fifo.fileSystemRepresentation,0600)==0,@"Create JSON FIFO");error=nil;
        Check(!HDReadJSONWithLimit(fifo,1024*1024,&error) && error.code==74,@"Reject FIFO without blocking");error=nil;
        Check(!HDReadJSONWithLimit(path,0,&error) && error.code==65,@"Reject invalid read bound");
        fprintf(stderr,"JSON files: %s (%lu failures)\n",failures?"FAILED":"passed",(unsigned long)failures);
        return failures?1:0;
    }
}
