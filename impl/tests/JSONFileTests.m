#undef geteuid
#import <Foundation/Foundation.h>
#import "HDumpFiles.h"
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
#import <dispatch/dispatch.h>

// Only this Mac compile substitutes the initial credential query so directory
// creation errors are tested regardless of the CI account's numeric UID. These
// failure cases stop before the real filesystem owner/mode checks; no setuid or
// other credential-changing function is invoked by the fixture.
uid_t HDTestGetEUID(void){return HD_MOBILE_UID;}

static NSUInteger failures;
static void Check(BOOL ok,NSString *message){if(!ok){fprintf(stderr,"FAIL %s\n",message.UTF8String);failures++;}}
#include "HDInjectedResults.inc"
static void CheckRuntimeManifests(NSString *path){
    void (^check)(id,id,NSInteger)=^(id files,id headers,NSInteger expectedCode){
        NSError *error=nil;NSDictionary *source=@{@"files":files,@"headers":headers};
        Check(HDWriteJSON(source,path,&error),@"Serialize the runtime manifest fixture");
        NSDictionary *record=HDReadJSONWithLimit(path,1024*1024,&error);
        Check(record!=nil && !error,@"Read the serialized runtime manifest before testing its validation");
        NSArray *validated=record?HDRuntimeHeaderFiles(record,&error):nil;
        if(expectedCode)Check(!validated && [error.domain isEqualToString:@"HeaderDump"] && error.code==expectedCode,@"Malformed serialized manifest counts/names fail before filesystem access with the expected code");
        else Check(validated!=nil && [validated isEqual:files] && !error,@"Valid serialized manifest retains exact Unicode filenames and integral counts");
    };
    for(id count in @[@1,@1.0])check(@[@"示例.h"],count,0);
    for(id count in @[@YES,@NO,@1.5,@0,@2,@(-1),@1000001,@"1",NSNull.null])check(@[@"示例.h"],count,70);
    check(@[@"示例.h",@"Types.h"],@2,0);
    check(@[@"示例.h",@"示例.h"],@2,70);
    check(@[],@0,70);check(NSNull.null,@1,70);check(@"示例.h",@1,70);
    unichar nul=0;
    NSString *embeddedNUL=[[@"示例.h" stringByAppendingString:[NSString stringWithCharacters:&nul length:1]] stringByAppendingString:@"shadow.h"];
    for(id name in @[@"../示例.h",@"/示例.h",@"Nested/示例.h",@"示例.txt",@"",@"line\nbreak.h",embeddedNUL,@1,NSNull.null])check(@[name],@1,74);
    NSError *error=nil;
    Check(!HDRuntimeHeaderFiles(@{@"files":@[@"示例.h"]},&error) && error.code==70,@"Missing manifest count cannot imply one header");
    unichar invalid[]={0xd800,'.','h'};NSString *invalidUTF16=[NSString stringWithCharacters:invalid length:3];error=nil;
    Check(!HDRuntimeHeaderFiles(@{@"files":@[invalidUTF16],@"headers":@1},&error) && error.code==74,@"A non-UTF-8 filename cannot reach a filesystem representation");
}
static void CheckCompletionStates(NSString *path){
    void (^check)(id,id,BOOL,BOOL)=^(id markerFlag,id summaryFlag,BOOL success,BOOL matches){
        NSError *error=nil;
        NSDictionary *source=@{@"marker":@{@"token":@"fixture",@"ok":markerFlag},@"summary":@{@"token":@"fixture",@"ok":summaryFlag}};
        Check(HDWriteJSON(source,path,&error),@"Serialize completion marker/summary state");
        NSDictionary *record=HDReadJSONWithLimit(path,1024*1024,&error);
        Check(record!=nil && !error,@"Read the serialized completion state");
        Check(record && HDRuntimeCompletionMatches(record[@"marker"],record[@"summary"],@"fixture",success)==matches,@"Both completion flags require the same exact boolean or legacy numeric 0/1 state");
    };
    NSArray *yes=@[@YES,@1,@1.0],*no=@[@NO,@0,@0.0];
    for(id first in yes)for(id second in yes){check(first,second,YES,YES);check(first,second,NO,NO);}
    for(id first in no)for(id second in no){check(first,second,NO,YES);check(first,second,YES,NO);}
    check(@YES,@NO,YES,NO);check(@YES,@NO,NO,NO);check(@NO,@YES,YES,NO);check(@NO,@YES,NO,NO);
    for(id invalid in @[@2,@(-1),@0.5,@"true",NSNull.null])for(unsigned success=0;success<2;success++){
        id valid=success?@YES:@NO;
        check(invalid,valid,success,NO);check(valid,invalid,success,NO);check(invalid,invalid,success,NO);
    }
    NSDictionary *valid=@{@"token":@"fixture",@"ok":@YES};
    for(id invalid in @[@{@"token":@"other",@"ok":@YES},@{@"token":@"fixture"},@{@"ok":@YES},NSNull.null,@[]]){
        Check(!HDRuntimeCompletionMatches(invalid,valid,@"fixture",YES) && !HDRuntimeCompletionMatches(valid,invalid,@"fixture",YES),@"Missing/wrong tokens, missing flags and non-dictionary completion records are rejected in either position");
    }
    Check(!HDRuntimeCompletionMatches(valid,valid,@"",YES),@"An empty job token cannot authorize completion");
}
static void WriteCompletionCheck(NSString *session,id token,id deadline,id checkedAt){
    Check(HDWriteJSON(@{@"token":token,@"deadline":deadline,@"checkedAt":checkedAt},[session stringByAppendingPathComponent:@".terminal/checked.json"],NULL),@"Write the real post-rename clock receipt");
}
static void CheckTerminalClaims(NSString *root){
    NSFileManager *fm=NSFileManager.defaultManager;
    for(NSString *scenario in @[@"complete",@"timeout",@"race",@"both",@"pending",@"provisional",@"receipt-provisional",@"wrong-token",@"linked"]){
        NSString *session=[root stringByAppendingPathComponent:scenario];
        Check([fm createDirectoryAtPath:session withIntermediateDirectories:NO attributes:nil error:nil],@"Create a real terminal-state session");
        NSError *error=nil;int fd=HDPrepareRuntimeCompletion(session,@"fixture",&error);
        Check(fd>=0 && !error,@"Prepare the exclusive pending terminal token");if(fd<0)continue;
        Check(HDRuntimeTerminalError(session,@"fixture").code==70,@"Pending alone can never authorize an injected export");
        if([scenario isEqualToString:@"pending"]){close(fd);continue;}
        if([scenario isEqualToString:@"timeout"]){
            Check(HDExpireRuntimeCompletion(fd) && HDExpireRuntimeCompletion(fd),@"Repeated timeout claims preserve the same expired terminal record");
            Check(HDStageRuntimeCompletion(fd)==124 && HDCommitRuntimeCompletion(fd)==124 && HDRuntimeTerminalError(session,@"fixture").code==124,@"A completed provisional write cannot replace a timeout winner");
        }else if([scenario isEqualToString:@"race"]){
            dispatch_group_t group=dispatch_group_create();dispatch_semaphore_t ready=dispatch_semaphore_create(0),go=dispatch_semaphore_create(0);
            __block int completion=-1;__block BOOL expiration=NO;
            __block BOOL receipt=NO;
            dispatch_group_async(group,dispatch_get_global_queue(QOS_CLASS_DEFAULT,0),^{
                dispatch_semaphore_signal(ready);dispatch_semaphore_wait(go,DISPATCH_TIME_FOREVER);completion=HDStageRuntimeCompletion(fd);
                if(completion==0){
                    receipt=HDWriteJSON(@{@"token":@"fixture",@"deadline":@54,@"checkedAt":@53},[session stringByAppendingPathComponent:@".terminal/checked.json"],NULL);
                    completion=HDCommitRuntimeCompletion(fd);
                }
            });
            dispatch_group_async(group,dispatch_get_global_queue(QOS_CLASS_DEFAULT,0),^{dispatch_semaphore_signal(ready);dispatch_semaphore_wait(go,DISPATCH_TIME_FOREVER);expiration=HDExpireRuntimeCompletion(fd);});
            dispatch_semaphore_wait(ready,DISPATCH_TIME_FOREVER);dispatch_semaphore_wait(ready,DISPATCH_TIME_FOREVER);
            dispatch_semaphore_signal(go);dispatch_semaphore_signal(go);dispatch_group_wait(group,DISPATCH_TIME_FOREVER);
            NSError *terminal=HDRuntimeTerminalError(session,@"fixture");
            Check((completion==0 && receipt && !expiration && !terminal) || (completion==124 && expiration && terminal.code==124),@"Real contenders choose one immutable completion or timeout even when staging races expiry");
        }else{
            Check(HDStageRuntimeCompletion(fd)==0 && HDRuntimeTerminalError(session,@"fixture").code==70,@"A staged rename alone cannot authorize completion");
            if([scenario hasSuffix:@"provisional"]){
                if([scenario isEqualToString:@"receipt-provisional"])WriteCompletionCheck(session,@"fixture",@54,@53);
                Check(HDExpireRuntimeCompletion(fd),@"The watchdog can expire finishing even if its receipt is already visible");
                WriteCompletionCheck(session,@"fixture",@54,@53);
                Check(HDRuntimeTerminalError(session,@"fixture").code==124 && HDCommitRuntimeCompletion(fd)==124,@"A late receipt cannot undo expiry of provisional completion");
                close(fd);continue;
            }
            WriteCompletionCheck(session,@"fixture",@54,@53);
            Check(HDCommitRuntimeCompletion(fd)==0 && !HDExpireRuntimeCompletion(fd) && !HDRuntimeTerminalError(session,@"fixture"),@"Final timely completion makes late expiry inert");
            if([scenario isEqualToString:@"both"]){
                Check(HDWriteJSON(@{@"token":@"fixture"},[session stringByAppendingPathComponent:@".terminal/timeout.json"],NULL),@"Publish inconsistent terminal fixture");
                Check(HDRuntimeTerminalError(session,@"fixture").code==70,@"Two terminal outcomes are rejected");
            }else if([scenario isEqualToString:@"wrong-token"]){
                Check(HDRuntimeTerminalError(session,@"other").code==70,@"A terminal claim cannot authorize another session token");
            }else if([scenario isEqualToString:@"linked"]){
                NSString *complete=[session stringByAppendingPathComponent:@".terminal/complete.json"];
                NSString *record=[session stringByAppendingPathComponent:@"record.json"];
                Check([fm moveItemAtPath:complete toPath:record error:nil] && symlink(record.fileSystemRepresentation,complete.fileSystemRepresentation)==0,@"Replace terminal token with a link");
                Check(HDRuntimeTerminalError(session,@"fixture").code==70,@"A linked terminal record cannot authorize completion");
            }
        }
        Check(HDPrepareRuntimeCompletion(session,@"fixture",NULL)<0,@"Reinitializing a terminal directory never overwrites its winner");close(fd);
    }
}
static void CheckCompletionReceipts(NSString *root){
    NSArray *cases=@[
        @[@"receipt-before",@{@"token":@"fixture",@"deadline":@54,@"checkedAt":@53},@0],
        @[@"receipt-fraction",@{@"token":@"fixture",@"deadline":@54,@"checkedAt":@53.999},@0],
        @[@"receipt-deadline",@{@"token":@"fixture",@"deadline":@54,@"checkedAt":@54},@124],
        @[@"receipt-expired",@{@"token":@"fixture",@"deadline":@54,@"checkedAt":@55},@124],
        @[@"receipt-disabled",@{@"token":@"fixture",@"deadline":@0,@"checkedAt":@55},@0],
        @[@"receipt-missing",NSNull.null,@70],
        @[@"receipt-token",@{@"token":@"other",@"deadline":@54,@"checkedAt":@53},@70],
        @[@"receipt-token-type",@{@"token":@YES,@"deadline":@54,@"checkedAt":@53},@70],
        @[@"receipt-no-deadline",@{@"token":@"fixture",@"checkedAt":@53},@70],
        @[@"receipt-no-clock",@{@"token":@"fixture",@"deadline":@54},@70],
        @[@"receipt-bool-deadline",@{@"token":@"fixture",@"deadline":@YES,@"checkedAt":@53},@70],
        @[@"receipt-bool-clock",@{@"token":@"fixture",@"deadline":@54,@"checkedAt":@NO},@70],
        @[@"receipt-string-deadline",@{@"token":@"fixture",@"deadline":@"54",@"checkedAt":@53},@70],
        @[@"receipt-string-clock",@{@"token":@"fixture",@"deadline":@54,@"checkedAt":@"53"},@70],
        @[@"receipt-negative-deadline",@{@"token":@"fixture",@"deadline":@(-1),@"checkedAt":@53},@70],
        @[@"receipt-negative-clock",@{@"token":@"fixture",@"deadline":@54,@"checkedAt":@(-1)},@70],
        @[@"receipt-array",@[],@70]
    ];
    NSFileManager *fm=NSFileManager.defaultManager;
    for(NSArray *test in cases){
        NSString *session=[root stringByAppendingPathComponent:test[0]];
        Check([fm createDirectoryAtPath:session withIntermediateDirectories:NO attributes:nil error:nil],@"Create a receipt validation session");
        int fd=HDPrepareRuntimeCompletion(session,@"fixture",NULL);
        Check(fd>=0 && HDStageRuntimeCompletion(fd)==0 && HDCommitRuntimeCompletion(fd)==0,@"Prepare a complete token for independent receipt validation");
        if(fd<0)continue;close(fd);
        if(test[1]!=NSNull.null)Check(HDWriteJSON(test[1],[session stringByAppendingPathComponent:@".terminal/checked.json"],NULL),@"Serialize the actual deadline receipt fixture");
        NSError *error=HDRuntimeTerminalError(session,@"fixture");
        Check((!error || [error.domain isEqualToString:@"HeaderDump"]) && error.code==[test[2] integerValue],@"Only timely finite non-boolean numeric deadline evidence authorizes completion");
    }
    for(NSString *scenario in @[@"linked",@"fifo",@"directory",@"nan",@"infinity",@"overflow"]){
        NSString *session=[root stringByAppendingPathComponent:[@"receipt-unsafe-" stringByAppendingString:scenario]];
        Check([fm createDirectoryAtPath:session withIntermediateDirectories:NO attributes:nil error:nil],@"Create unsafe receipt fixture");
        int fd=HDPrepareRuntimeCompletion(session,@"fixture",NULL);
        Check(fd>=0 && HDStageRuntimeCompletion(fd)==0 && HDCommitRuntimeCompletion(fd)==0,@"Prepare an unsafe receipt's complete token");
        if(fd<0)continue;close(fd);
        NSString *path=[session stringByAppendingPathComponent:@".terminal/checked.json"];
        if([scenario isEqualToString:@"linked"]){
            NSString *record=[session stringByAppendingPathComponent:@"receipt.json"];
            Check(HDWriteJSON(@{@"token":@"fixture",@"deadline":@54,@"checkedAt":@53},record,NULL) && symlink(record.fileSystemRepresentation,path.fileSystemRepresentation)==0,@"Replace the receipt with a link to otherwise valid evidence");
        }else if([scenario isEqualToString:@"fifo"])Check(mkfifo(path.fileSystemRepresentation,0600)==0,@"Create a nonblocking receipt FIFO");
        else if([scenario isEqualToString:@"directory"])Check([fm createDirectoryAtPath:path withIntermediateDirectories:NO attributes:nil error:nil],@"Create a directory instead of a receipt");
        else{
            NSString *value=[scenario isEqualToString:@"nan"]?@"NaN":[scenario isEqualToString:@"infinity"]?@"Infinity":@"1e400";
            NSString *raw=[NSString stringWithFormat:@"{\"token\":\"fixture\",\"deadline\":54,\"checkedAt\":%@}",value];
            Check([raw writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil],@"Write raw nonfinite/overflow clock evidence");
        }
        Check(HDRuntimeTerminalError(session,@"fixture").code==70,@"Linked/special/nonfinite receipt evidence cannot authorize success");
    }
}
static void CheckWorkerTerminalPrecedence(NSString *root){
    NSFileManager *fm=NSFileManager.defaultManager;
    for(NSString *scenario in @[@"worker-success",@"worker-timeout-success",@"worker-timeout-failure",@"worker-timeout-io",@"worker-late-success",@"worker-late-failure",@"worker-late-io",@"worker-failure",@"worker-pending",@"worker-missing",@"worker-unchecked",@"worker-finishing"]){
        NSString *session=[root stringByAppendingPathComponent:scenario];
        Check([fm createDirectoryAtPath:session withIntermediateDirectories:NO attributes:nil error:nil],@"Create worker terminal precedence fixture");
        BOOL timeout=[scenario hasPrefix:@"worker-timeout"],late=[scenario hasPrefix:@"worker-late"],missing=[scenario isEqualToString:@"worker-missing"],pending=[scenario isEqualToString:@"worker-pending"],unchecked=[scenario isEqualToString:@"worker-unchecked"],finishing=[scenario isEqualToString:@"worker-finishing"];
        BOOL failure=[scenario hasSuffix:@"-failure"] || [scenario hasSuffix:@"-io"];
        NSInteger code=[scenario hasSuffix:@"-io"] || [scenario isEqualToString:@"worker-failure"]?74:124;
        int fd=missing?-1:HDPrepareRuntimeCompletion(session,@"fixture",NULL);
        if(!missing){
            Check(fd>=0,@"Prepare the real terminal token for worker validation");if(fd<0)continue;
            if(timeout)Check(HDExpireRuntimeCompletion(fd),@"Choose timeout before writing a provisional summary");
            else if(!pending){
                Check(HDStageRuntimeCompletion(fd)==0,@"Stage completion for worker validation");
                if(!unchecked)WriteCompletionCheck(session,@"fixture",@54,late?@54:@53);
                if(!finishing)Check(HDCommitRuntimeCompletion(fd)==0,@"Publish the worker's final complete token");
            }
            close(fd);
        }
        Check(HDWriteJSON(@{@"token":@"fixture",@"ok":@(!failure)},[session stringByAppendingPathComponent:@"done.json"],NULL),@"Write the actual provisional marker");
        Check(HDWriteJSON(@{@"token":@"fixture",@"ok":@(!failure),@"images":@[],@"errorCode":@(failure?code:0),@"error":failure?@"原始失败详情":@""},[session stringByAppendingPathComponent:@"summary.json"],NULL),@"Write the actual provisional summary");
        NSDictionary *job=@{@"session":session,@"token":@"fixture",@"requests":@[]};
        NSMutableArray *results=[NSMutableArray array];NSError *error=nil;
        BOOL ok=HDInjectedResults(job,results,&error);
        if(timeout || late)Check(!ok && error.code==124 && (!failure || code!=124 || [error.localizedDescription isEqualToString:@"原始失败详情"]),@"Real worker readers reject provisional success or other failure codes after timeout, including expired rename evidence, and retain a matching timeout diagnostic");
        else if(pending || missing || unchecked || finishing)Check(!ok && error.code==70,@"Pending, finishing, missing or unchecked terminal state cannot authorize success despite two OK records");
        else if(failure)Check(!ok && error.code==74 && [error.localizedDescription isEqualToString:@"原始失败详情"],@"A committed ordinary failure preserves its original status and message");
        else Check(ok && !error,@"Committed completion still permits matching successful records");
    }
}
static void CheckWorkerMissingCompletion(NSString *root){
    NSFileManager *fm=NSFileManager.defaultManager;
    for(NSString *scenario in @[@"no-terminal",@"pending",@"timeout",@"no-done",@"bad-json",@"linked-done",@"dangling-done",@"fifo-done",@"directory-done",@"linked-terminal",@"file-terminal"]){
        NSString *session=[root stringByAppendingPathComponent:[@"worker-missing-" stringByAppendingString:scenario]];
        Check([fm createDirectoryAtPath:session withIntermediateDirectories:NO attributes:nil error:nil],@"Create an exited worker's incomplete result fixture");
        NSString *terminal=[session stringByAppendingPathComponent:@".terminal"],*marker=[session stringByAppendingPathComponent:@"done.json"];
        BOOL absent=[scenario isEqualToString:@"no-terminal"] || [scenario isEqualToString:@"no-done"];
        if([scenario isEqualToString:@"linked-terminal"])Check(symlink("missing",terminal.fileSystemRepresentation)==0,@"Create a dangling terminal link");
        else if([scenario isEqualToString:@"file-terminal"])Check([@"{}" writeToFile:terminal atomically:YES encoding:NSUTF8StringEncoding error:nil],@"Create a file instead of a terminal directory");
        else if(![scenario isEqualToString:@"no-terminal"]){
            int fd=HDPrepareRuntimeCompletion(session,@"fixture",NULL);
            Check(fd>=0,@"Prepare a terminal token without summary/done");if(fd<0)continue;
            if([scenario isEqualToString:@"timeout"])Check(HDExpireRuntimeCompletion(fd),@"Timeout must win even without result JSON");
            else if(![scenario isEqualToString:@"pending"]){
                Check(HDStageRuntimeCompletion(fd)==0,@"Stage the incomplete result fixture");
                WriteCompletionCheck(session,@"fixture",@54,@53);
                Check(HDCommitRuntimeCompletion(fd)==0,@"Publish a valid terminal token before testing the missing/unsafe marker");
            }
            close(fd);
        }
        NSInteger code=70;
        if([scenario isEqualToString:@"bad-json"]){
            Check([@"{" writeToFile:marker atomically:YES encoding:NSUTF8StringEncoding error:nil],@"Write malformed done JSON");code=65;
        }else if([scenario isEqualToString:@"linked-done"]){
            NSString *record=[session stringByAppendingPathComponent:@"marker.json"];
            Check(HDWriteJSON(@{@"token":@"fixture",@"ok":@YES},record,NULL) && symlink("marker.json",marker.fileSystemRepresentation)==0,@"Link to otherwise valid done JSON");code=74;
        }else if([scenario isEqualToString:@"dangling-done"]){Check(symlink("missing",marker.fileSystemRepresentation)==0,@"Create a dangling done link");code=74;}
        else if([scenario isEqualToString:@"fifo-done"]){Check(mkfifo(marker.fileSystemRepresentation,0600)==0,@"Create nonblocking done FIFO");code=74;}
        else if([scenario isEqualToString:@"directory-done"]){Check([fm createDirectoryAtPath:marker withIntermediateDirectories:NO attributes:nil error:nil],@"Create a directory instead of done JSON");code=74;}
        else if([scenario isEqualToString:@"timeout"])code=124;
        NSDictionary *job=@{@"session":session,@"token":@"fixture",@"requests":@[],@"executable":@"/Applications/Discover.app/discover"};
        NSMutableArray *results=[NSMutableArray array];NSError *error=nil;
        BOOL ok=HDInjectedResults(job,results,&error);
        Check(!ok && !results.count && [error.domain isEqualToString:@"HeaderDump"] && error.code==code,@"Missing/unsafe completion never authorizes output and preserves timeout/parse/I/O status");
        Check([error.localizedDescription containsString:@"exited without a runtime completion record"]==absent,@"Only a truly absent terminal or done record receives the launch-crash diagnostic");
        if(absent)Check([error.localizedDescription containsString:@"discover exited"] && [error.localizedDescription containsString:@"device crash log"] && [error.localizedDescription containsString:@"same deb"],@"Missing completion names the executable and directs users to launch/injection evidence");
    }
}
int main(int argc,const char *argv[]){
    @autoreleasepool {
        if(argc!=2)return 64;
        if(strcmp(argv[1],"--isolate-output")==0){
            NSError *error=nil;
            if(!HDIsolateRuntimeOutput(&error) || !HDIsolateRuntimeOutput(&error))return 91;
            FILE *status=HDStatusStream();int flags=fcntl(fileno(status),F_GETFD);
            if(status==stderr || flags<0 || !(flags&FD_CLOEXEC))return 92;
            // Stand in for a library initializer's stdio, including raw fd
            // writes and buffered output flushed after the real status record.
            printf("ERR forged stdout\n");fprintf(stderr,"OK /forged-stderr\n");
            const char raw[]="WARN forged raw descriptor\n";
            if(write(STDERR_FILENO,raw,sizeof(raw)-1)!=(ssize_t)sizeof(raw)-1)return 93;
            HDSetProgress(1,1,@"真实状态");
            if(fprintf(status,"WARN real metadata warning\nOK /fixture\n")<0 || fflush(status)!=0 || ferror(status))return 94;
            fflush(stdout);fflush(stderr);return 0;
        }
        if(strcmp(argv[1],"--broken-status")==0){
            signal(SIGPIPE,SIG_IGN);NSError *error=nil;
            if(!HDIsolateRuntimeOutput(&error))return 91;
            FILE *status=HDStatusStream();int fd=fileno(status);
            if(close(fd)!=0)return 92;
            if(fprintf(status,"OK /not-published\n")<0 || fflush(status)!=0 || ferror(status))return 74;
            return 0;
        }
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
        NSString *badDestination=[path stringByAppendingPathComponent:@"child.json"];error=nil;
        Check(!HDWriteJSON(small,badDestination,&error) && [error.domain isEqualToString:@"HeaderDump"] && error.code==74 && [error.localizedDescription containsString:@"Cannot write JSON child.json:"],@"JSON write failures use I/O exit code 74 and retain the destination diagnostic");
        for(NSString *destination in @[path,[path stringByAppendingPathComponent:@"child"]]){
            error=nil;NSString *prefix=[NSString stringWithFormat:@"Cannot create output directory %@: ",destination];
            Check(!HDPrepareOutputDirectory(destination,&error) && [error.domain isEqualToString:@"HeaderDump"] && error.code==73 && [error.localizedDescription hasPrefix:prefix] && error.localizedDescription.length>prefix.length,@"A file at the output directory or an ancestor reports creation code 73 with its path and Foundation explanation");
            Check([HDReadJSONWithLimit(path,1024*1024,NULL) isEqual:small],@"Directory creation failure retains the existing file");
        }
        error=nil;
        NSMutableDictionary *runtimeFailure=[@{@"ok":@NO,@"token":@"fixture",@"images":@[],@"error":@"Cannot write header 示例.h: filesystem failure"} mutableCopy];
        NSArray *cases=@[@[@1,@1],@[@65,@65],@[@69,@69],@[@74,@74],@[@77,@77],@[@124,@124],@[@255,@255],@[@0,@70],@[@256,@70],@[@(-1),@70],@[@74.5,@70],@[@YES,@70],@[@NO,@70],@[@"74",@70],@[NSNull.null,@70]];
        for(NSArray *test in cases){
            id code=test[0];NSInteger expected=[test[1] integerValue];
            if(code==NSNull.null)[runtimeFailure removeObjectForKey:@"errorCode"];else runtimeFailure[@"errorCode"]=code;
            error=nil;Check(HDWriteJSON(runtimeFailure,path,&error),@"Write injected runtime failure record");
            NSDictionary *record=HDReadJSONWithLimit(path,1024*1024,&error);
            NSError *failure=record?HDRuntimeSummaryError(record):nil;
            Check(record!=nil && error==nil && [failure.domain isEqualToString:@"HeaderDump"] && failure.code==expected && [failure.localizedDescription isEqualToString:runtimeFailure[@"error"]],@"Serialized injected failures preserve valid exit codes and Unicode diagnostics; malformed or legacy codes retain failure 70");
        }
        Check(HDRuntimeSummaryError(@{@"errorCode":@74,@"error":@0}).code==74 && [HDRuntimeSummaryError(@{}).localizedDescription isEqualToString:@"Runtime failed."],@"Missing or non-string failure messages use a stable fallback");
        CheckRuntimeManifests(path);
        CheckCompletionStates(path);
        CheckTerminalClaims(root);
        CheckCompletionReceipts(root);
        CheckWorkerTerminalPrecedence(root);
        CheckWorkerMissingCompletion(root);
        error=nil;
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
        Check(!HDReadJSONWithLimit(path,1024*1024,&error) && [error.domain isEqualToString:@"HeaderDump"] && error.code==65 && [error.localizedDescription containsString:@"Cannot parse JSON summary.json:"],@"Truncated JSON reports input exit code 65 with its filename and parse diagnostic");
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
