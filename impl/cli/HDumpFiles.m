#import <dispatch/dispatch.h>
#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#import "HDumpFiles.h"
#import "HDumpDeadlines.h"
#import <CoreFoundation/CoreFoundation.h>
#import <CommonCrypto/CommonDigest.h>
#import <roothide.h>
#include <fcntl.h>
#include <grp.h>
#include <limits.h>
#include <math.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <unistd.h>
#include <zlib.h>

NSError *HDError(NSInteger code, NSString *message) {
    return [NSError errorWithDomain:@"HeaderDump" code:code userInfo:@{NSLocalizedDescriptionKey:message ?: @"Unknown error"}];
}
static BOOL HDHasPrefix(NSString *p, NSString *root) {
    return [p isEqualToString:root] || [p hasPrefix:[root stringByAppendingString:@"/"]];
}
static BOOL HDHasHostView(void) {
    static BOOL result; static dispatch_once_t once;
    dispatch_once(&once, ^{
        struct stat a,b,c;
        result = stat("/", &a)==0 && stat("/rootfs", &b)==0 &&
            (a.st_dev!=b.st_dev || a.st_ino!=b.st_ino) && stat("/rootfs/private/var/mobile", &c)==0;
    });
    return result;
}
NSString *HDHostPath(NSString *path) {
    if (!path.isAbsolutePath || !HDHasHostView() || HDHasPrefix(path,@"/rootfs")) return path;
    return [@"/rootfs" stringByAppendingString:path];
}
NSString *HDRealPath(NSString *view) {
    // F_GETPATH bypasses the RootHide view, as in MntKit's MKPaths.
    NSString *ancestor=view.stringByStandardizingPath;
    NSMutableArray<NSString *> *tail=[NSMutableArray array];
    int fd=-1;
    while ((fd=open(ancestor.fileSystemRepresentation,O_RDONLY|O_CLOEXEC|O_NONBLOCK))<0 && ancestor.length>1) {
        if(errno!=ENOENT && errno!=ENOTDIR)break;
        [tail insertObject:ancestor.lastPathComponent atIndex:0];
        ancestor=ancestor.stringByDeletingLastPathComponent;
    }
    char path[PATH_MAX] = {0};
    long rc = fd < 0 ? -1 : syscall(SYS_fcntl,fd,F_GETPATH,path);
    if (fd>=0) close(fd);
    NSString *real = rc==0 && path[0]=='/' ? @(path) : ancestor;
    for(NSString *component in tail)real=[real stringByAppendingPathComponent:component];
    if (HDHasHostView() && HDHasPrefix(real,@"/rootfs")) real = [real substringFromIndex:7];
    return real.length ? real : @"/";
}
NSString *HDJBPath(const char *logical) {
    const char *p = jbroot(logical);
    if (!p || p[0]!='/') return nil;
    NSString *path = @(p);
    if ([path isEqualToString:@(logical)] && HDHasHostView()) return path;
    return HDHostPath(path);
}
NSString *HDSafeName(NSString *name) {
    NSMutableString *s=[NSMutableString string];
    for (NSUInteger i=0;i<MIN(name.length,160u);i++) {
        unichar c=[name characterAtIndex:i];
        [s appendFormat:@"%C", ((c>='a'&&c<='z')||(c>='A'&&c<='Z')||(c>='0'&&c<='9')||c=='_'||c=='-'||c=='.')?c:'_'];
    }
    if (!s.length || [s isEqualToString:@"."] || [s isEqualToString:@".."]) return @"image";
    return s;
}
NSString *HDDefaultOutputPath(NSString *name,NSString *mode) {
    NSString *safe=HDSafeName(name);
    // The app's export inventory skips hidden entries. Match its automatic
    // naming rule so a dot-prefixed CLI target and sibling ZIP stay visible.
    if([safe hasPrefix:@"."])safe=[@"_" stringByAppendingString:safe];
    return [@"/var/mobile/Documents/HeaderDump" stringByAppendingPathComponent:[NSString stringWithFormat:@"%@-%@",safe,mode]];
}
BOOL HDSetMobileCredentials(NSError **error) {
    gid_t groups[]={HD_MOBILE_GID};
    if (geteuid()==0 && (setgroups(1,groups)!=0 || setgid(HD_MOBILE_GID)!=0 || setuid(HD_MOBILE_UID)!=0)) {
        if(error)*error=HDError(77,@(strerror(errno))); return NO;
    }
    if (getuid()!=HD_MOBILE_UID || geteuid()!=HD_MOBILE_UID || getgid()!=HD_MOBILE_GID || getegid()!=HD_MOBILE_GID) {
        if(error)*error=HDError(77,@"Output workers must run as mobile:mobile (501:501)."); return NO;
    }
    umask(022); return YES;
}
BOOL HDPrepareOutputDirectory(NSString *path,NSError **error) {
    if (geteuid()!=HD_MOBILE_UID) { if(error)*error=HDError(77,@"Refusing to create output with root credentials.");return NO; }
    if (!path.isAbsolutePath) { if(error)*error=HDError(64,@"Output must be an absolute path.");return NO; }
    NSFileManager *fm=NSFileManager.defaultManager;
    NSError *failure=nil;
    if (![fm createDirectoryAtPath:path withIntermediateDirectories:YES attributes:@{NSFilePosixPermissions:@0755} error:&failure]) {
        if(error)*error=HDError(73,[NSString stringWithFormat:@"Cannot create output directory %@: %@",path,failure.localizedDescription?:@"Creation failed."]);return NO;
    }
    struct stat st;
    if (lstat(path.fileSystemRepresentation,&st)!=0 || !S_ISDIR(st.st_mode) || st.st_uid!=HD_MOBILE_UID || st.st_gid!=HD_MOBILE_GID) {
        if(error)*error=HDError(73,@"Output must be a directory owned by mobile:mobile, without a final symlink.");return NO;
    }
    NSArray *items=[fm contentsOfDirectoryAtPath:path error:&failure];
    if (!items) { if(error)*error=HDError(74,[NSString stringWithFormat:@"Cannot read output directory %@: %@",path,failure.localizedDescription?:@"Read failed."]);return NO; }
    if (items.count) { if(error)*error=HDError(73,@"Output directory is not empty; choose a new -o directory.");return NO; }
    return YES;
}
BOOL HDWriteJSON(id object,NSString *path,NSError **error) {
    NSError *failure=nil;
    NSData *data=[NSJSONSerialization dataWithJSONObject:object options:NSJSONWritingPrettyPrinted|NSJSONWritingSortedKeys error:&failure];
    if(!data){if(error)*error=HDError(65,[NSString stringWithFormat:@"Cannot encode JSON %@: %@",path.lastPathComponent,failure.localizedDescription?:@"Invalid JSON object."]);return NO;}
    if(![data writeToFile:path options:NSDataWritingAtomic error:&failure]){
        if(error)*error=HDError(74,[NSString stringWithFormat:@"Cannot write JSON %@: %@",path.lastPathComponent,failure.localizedDescription?:@"Write failed."]);return NO;
    }
    return YES;
}
id HDReadJSON(NSString *path) {
    return HDReadJSONWithLimit(path,8u*1024u*1024u,NULL);
}
id HDReadJSONWithLimit(NSString *path,NSUInteger limit,NSError **error) {
    if(!limit || limit>HD_JSON_SUMMARY_LIMIT){if(error)*error=HDError(65,@"Invalid JSON size limit.");return nil;}
    int fd=open(path.fileSystemRepresentation,O_RDONLY|O_CLOEXEC|O_NOFOLLOW|O_NONBLOCK);
    if(fd<0){if(error)*error=HDError(74,[NSString stringWithFormat:@"Cannot open JSON %@: %s",path.lastPathComponent,strerror(errno)]);return nil;}
    struct stat st;
    if(fstat(fd,&st)!=0 || !S_ISREG(st.st_mode) || st.st_size<0){close(fd);if(error)*error=HDError(74,@"JSON input is not a readable regular file.");return nil;}
    if((uint64_t)st.st_size>limit){close(fd);if(error)*error=HDError(65,[NSString stringWithFormat:@"JSON %@ exceeds its %lu MiB limit.",path.lastPathComponent,(unsigned long)(limit/(1024u*1024u))]);return nil;}
    NSMutableData *data=[NSMutableData dataWithLength:(NSUInteger)st.st_size];
    NSUInteger offset=0;BOOL ok=YES;
    while(offset<data.length){
        ssize_t n=read(fd,(uint8_t *)data.mutableBytes+offset,data.length-offset);
        if(n<0 && errno==EINTR)continue;
        if(n<=0){ok=NO;break;}offset+=(NSUInteger)n;
    }
    if(ok){
        char extra;ssize_t count;do{count=read(fd,&extra,1);}while(count<0 && errno==EINTR);
        if(count!=0)ok=NO;
    }
    close(fd);
    if(!ok){if(error)*error=HDError(74,@"JSON input changed or could not be completely read.");return nil;}
    NSError *failure=nil;id object=[NSJSONSerialization JSONObjectWithData:data options:0 error:&failure];
    // Cocoa's parse code (e.g. 3840) is not a CLI exit status. Keep the
    // underlying explanation, but classify malformed marker/summary data as 65.
    if(!object && error)*error=HDError(65,[NSString stringWithFormat:@"Cannot parse JSON %@: %@",path.lastPathComponent,failure.localizedDescription?:@"Invalid JSON data."]);
    return object;
}
NSError *HDRuntimeSummaryError(NSDictionary *summary) {
    NSInteger status=70;id number=summary[@"errorCode"],message=summary[@"error"];
    if([number isKindOfClass:NSNumber.class] && CFGetTypeID((__bridge CFTypeRef)number)!=CFBooleanGetTypeID()){
        double value=[number doubleValue];
        // Reject zero, out-of-range and fractional values before the cast. A
        // malformed or legacy failure record must never become exit status 0.
        if(value>=1 && value<=255 && value==(double)(NSInteger)value)status=(NSInteger)value;
    }
    return HDError(status,[message isKindOfClass:NSString.class] && [message length]?message:@"Runtime failed.");
}
BOOL HDRuntimeCompletionMatches(id marker,id summary,NSString *token,BOOL success) {
    if(!token.length || ![marker isKindOfClass:NSDictionary.class] || ![summary isKindOfClass:NSDictionary.class])return NO;
    if(![marker[@"token"] isEqual:token] || ![summary[@"token"] isEqual:token])return NO;
    id done=marker[@"ok"],finished=summary[@"ok"];
    // Constructors historically emitted numeric 0/1 as well as JSON booleans.
    // boolValue would also accept unrelated nonzero/fractional metadata as OK.
    double expected=success?1.0:0.0;
    return [done isKindOfClass:NSNumber.class] && [finished isKindOfClass:NSNumber.class] && [done doubleValue]==expected && [finished doubleValue]==expected;
}
int HDPrepareRuntimeCompletion(NSString *session,NSString *token,NSError **error) {
    NSError *failure=nil;
    NSData *data=token.length?[NSJSONSerialization dataWithJSONObject:@{@"token":token} options:0 error:&failure]:nil;
    int root=-1,state=-1,pending=-1;BOOL ready=NO;
    if(data){
        root=open(session.fileSystemRepresentation,O_RDONLY|O_DIRECTORY|O_CLOEXEC|O_NOFOLLOW);
        if(root>=0 && mkdirat(root,".terminal",0700)==0){
            state=openat(root,".terminal",O_RDONLY|O_DIRECTORY|O_CLOEXEC|O_NOFOLLOW);
            if(state>=0)pending=openat(state,"pending.json",O_WRONLY|O_CREAT|O_EXCL|O_CLOEXEC|O_NOFOLLOW,0600);
            if(pending>=0){
                const uint8_t *cursor=data.bytes;NSUInteger remaining=data.length;ready=YES;
                while(remaining){
                    ssize_t count=write(pending,cursor,remaining);
                    if(count<0 && errno==EINTR)continue;
                    if(count<=0){ready=NO;break;}
                    cursor+=count;remaining-=(NSUInteger)count;
                }
            }
        }
    }
    int saved=errno;
    if(pending>=0 && close(pending)!=0){ready=NO;saved=errno;}
    if(root>=0)close(root);
    if(!ready){
        if(state>=0)close(state);
        if(error)*error=HDError(74,[NSString stringWithFormat:@"Cannot prepare runtime terminal state: %@",failure.localizedDescription?:@(strerror(saved?:EINVAL))]);
        return -1;
    }
    return state;
}
int HDStageRuntimeCompletion(int descriptor) {
    if(renameat(descriptor,"pending.json",descriptor,"finishing.json")==0)return 0;
    struct stat st;
    return errno==ENOENT && fstatat(descriptor,"timeout.json",&st,AT_SYMLINK_NOFOLLOW)==0?124:74;
}
int HDCommitRuntimeCompletion(int descriptor) {
    if(renameat(descriptor,"finishing.json",descriptor,"complete.json")==0)return 0;
    struct stat st;
    return errno==ENOENT && fstatat(descriptor,"timeout.json",&st,AT_SYMLINK_NOFOLLOW)==0?124:74;
}
BOOL HDExpireRuntimeCompletion(int descriptor) {
    if(renameat(descriptor,"pending.json",descriptor,"timeout.json")==0)return YES;
    if(errno!=ENOENT)return YES;
    // pending may have moved to finishing while the timer was starting. Claim
    // the same finishing source as the final publisher; a delayed timeout can
    // never revoke a complete record that has already won this second rename.
    if(renameat(descriptor,"finishing.json",descriptor,"timeout.json")==0)return YES;
    if(errno!=ENOENT)return YES;
    struct stat st;
    return !(fstatat(descriptor,"complete.json",&st,AT_SYMLINK_NOFOLLOW)==0 && S_ISREG(st.st_mode));
}
NSError *HDRuntimeTerminalError(NSString *session,NSString *token) {
    NSString *directory=[session stringByAppendingPathComponent:@".terminal"];
    int fd=open(directory.fileSystemRepresentation,O_RDONLY|O_DIRECTORY|O_CLOEXEC|O_NOFOLLOW);
    if(fd<0)return HDError(70,@"Injected runtime has no committed terminal state.");
    struct stat completed,expired,pending,finishing;int completeError=0,timeoutError=0,pendingError=0,finishingError=0;
    BOOL hasComplete=fstatat(fd,"complete.json",&completed,AT_SYMLINK_NOFOLLOW)==0;
    if(!hasComplete)completeError=errno;
    BOOL hasTimeout=fstatat(fd,"timeout.json",&expired,AT_SYMLINK_NOFOLLOW)==0;
    if(!hasTimeout)timeoutError=errno;
    BOOL hasPending=fstatat(fd,"pending.json",&pending,AT_SYMLINK_NOFOLLOW)==0;
    if(!hasPending)pendingError=errno;
    BOOL hasFinishing=fstatat(fd,"finishing.json",&finishing,AT_SYMLINK_NOFOLLOW)==0;
    if(!hasFinishing)finishingError=errno;
    close(fd);
    if((completeError && completeError!=ENOENT) || (timeoutError && timeoutError!=ENOENT) || (pendingError && pendingError!=ENOENT) || (finishingError && finishingError!=ENOENT))
        return HDError(74,@"Cannot inspect injected runtime terminal state.");
    if(hasComplete==hasTimeout || hasPending || hasFinishing || !(hasTimeout?S_ISREG(expired.st_mode):S_ISREG(completed.st_mode)))
        return HDError(70,@"Injected runtime terminal state is incomplete or inconsistent.");
    NSError *failure=nil;
    id record=HDReadJSONWithLimit([directory stringByAppendingPathComponent:(hasTimeout?@"timeout.json":@"complete.json")],4096,&failure);
    if(![record isKindOfClass:NSDictionary.class] || !token.length || ![record[@"token"] isEqual:token])
        return failure?:HDError(70,@"Injected runtime terminal token does not match the request.");
    if(hasTimeout)return HDError(124,@"Injected export timed out before committing completion; retry with --image.");
    // The staging rename may itself consume the remaining time. The final
    // token needs its writer's matching post-stage clock observation too.
    id check=HDReadJSONWithLimit([directory stringByAppendingPathComponent:@"checked.json"],4096,NULL);
    if(![check isKindOfClass:NSDictionary.class] || ![check[@"token"] isEqual:token])
        return HDError(70,@"Injected runtime completion lacks its matching deadline check.");
    id deadline=check[@"deadline"],checkedAt=check[@"checkedAt"];
    if(![deadline isKindOfClass:NSNumber.class] || ![checkedAt isKindOfClass:NSNumber.class] || CFGetTypeID((__bridge CFTypeRef)deadline)==CFBooleanGetTypeID() || CFGetTypeID((__bridge CFTypeRef)checkedAt)==CFBooleanGetTypeID())
        return HDError(70,@"Injected runtime completion has an invalid deadline check.");
    double end=[deadline doubleValue],observed=[checkedAt doubleValue];
    if(!isfinite(end) || !isfinite(observed) || end<0 || observed<0)
        return HDError(70,@"Injected runtime completion has an invalid deadline check.");
    return end>0 && observed>=end?HDError(124,[NSString stringWithFormat:@"Injected metadata export exceeded its %d-second time budget; retry with --image.",HD_METADATA_BUDGET_SECONDS]):nil;
}
NSArray<NSString *> *HDRuntimeHeaderFiles(NSDictionary *image,NSError **error) {
    id files=image[@"files"],headers=image[@"headers"];
    // boolValue/unsignedIntegerValue accept true and truncate fractions. A
    // manifest count must describe exactly the bounded array received over JSON.
    if(![files isKindOfClass:NSArray.class] || ![headers isKindOfClass:NSNumber.class] || CFGetTypeID((__bridge CFTypeRef)headers)==CFBooleanGetTypeID() || ![files count] || [files count]>1000000 || [headers doubleValue]!=(double)[files count]){
        if(error)*error=HDError(70,@"Runtime summary has an invalid header manifest.");return nil;
    }
    for(id file in files){
        // NSString can contain NUL, but filesystemRepresentation is a C string.
        // Reject controls before a truncated name can identify a different file.
        if(![file isKindOfClass:NSString.class] || ![file isEqual:[file lastPathComponent]] || ![[file pathExtension] isEqualToString:@"h"] || [file rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location!=NSNotFound || ![file dataUsingEncoding:NSUTF8StringEncoding]){
            if(error)*error=HDError(74,@"Runtime header manifest contains an unsafe filename.");return nil;
        }
    }
    if([NSSet setWithArray:files].count!=[files count]){
        if(error)*error=HDError(70,@"Runtime summary has an invalid header manifest.");return nil;
    }
    return files;
}
NSString *HDProtocolText(NSString *text) {
    NSMutableString *line=[NSMutableString string];
    NSUInteger limit=MIN(text.length,4096u);
    for(NSUInteger i=0;i<limit;i++){
        unichar c=[text characterAtIndex:i];
        if(c>=0xd800 && c<=0xdbff && i+1<text.length){
            unichar low=[text characterAtIndex:i+1];
            if(low>=0xdc00 && low<=0xdfff){
                // Never leave half a Unicode scalar at the protocol bound:
                // NSString.UTF8String would otherwise fail for the entire line.
                if(i+1>=limit)break;
                unichar pair[]={c,low};[line appendString:[NSString stringWithCharacters:pair length:2]];i++;continue;
            }
        }
        if(c>=0xd800 && c<=0xdfff)c=0xfffd;
        [line appendFormat:@"%C",(c<32 || c==127 || c==0x2028 || c==0x2029)?' ':c];
    }
    return line;
}
static FILE *hdStatusStream;
static BOOL hdRuntimeOutputIsolated;
FILE *HDStatusStream(void) {return hdStatusStream?:stderr;}
BOOL HDIsolateRuntimeOutput(NSError **error) {
    if(hdRuntimeOutputIsolated)return YES;
    if(fflush(stdout)!=0 || fflush(stderr)!=0 || ferror(stdout) || ferror(stderr)){
        if(error)*error=HDError(74,@"Cannot flush output before isolating runtime library logs.");return NO;
    }
    if(!hdStatusStream){
        // fd 3 belongs to the supervisor IPC channel. This stream lives for the
        // worker's lifetime and must not leak across a library's later exec.
        int descriptor=fcntl(STDERR_FILENO,F_DUPFD_CLOEXEC,4);
        if(descriptor<0){if(error)*error=HDError(74,@"Cannot preserve the runtime status channel.");return NO;}
        hdStatusStream=fdopen(descriptor,"w");
        if(!hdStatusStream){close(descriptor);if(error)*error=HDError(74,@"Cannot open the runtime status stream.");return NO;}
    }
    int sink=open("/dev/null",O_WRONLY|O_CLOEXEC);
    if(sink>=0 && sink<=STDERR_FILENO){int high=fcntl(sink,F_DUPFD_CLOEXEC,4);close(sink);sink=high;}
    BOOL ok=sink>=0 && dup2(sink,STDOUT_FILENO)>=0 && dup2(sink,STDERR_FILENO)>=0;
    if(sink>=0)close(sink);
    if(!ok){if(error)*error=HDError(74,@"Cannot isolate runtime library logs from export status.");return NO;}
    // Keep the dedicated stream even on partial redirection failure, so HDFail
    // can still reach the caller after stderr has been redirected.
    hdRuntimeOutputIsolated=YES;return YES;
}
void HDSetProgress(NSUInteger done,NSUInteger total,NSString *item) {
    NSString *line=HDProtocolText(item);
    FILE *status=HDStatusStream();
    fprintf(status,"PROGRESS %lu/%lu %s\n",(unsigned long)done,(unsigned long)total,line.UTF8String ?: ""); fflush(status);
}

// Streaming ZIP32 (STORE, UTF-8 names, data descriptors). No dependency on an installed zip tool.
static BOOL HDPut(int fd,const void *bytes,size_t n) {
    const uint8_t *p=bytes;
    while(n) { ssize_t k=write(fd,p,n);if(k<0&&errno==EINTR)continue;if(k<=0)return NO;p+=k;n-=(size_t)k; } return YES;
}
static BOOL HDLE(int fd,uint32_t v,unsigned n) {
    uint8_t b[4];for(unsigned i=0;i<n;i++)b[i]=(uint8_t)(v>>(8*i));return HDPut(fd,b,n);
}
static NSString *HDZipDirectory(int out,NSString *path,NSMutableArray<NSDictionary *> *central) {
    NSData *name=[[path stringByAppendingString:@"/"] dataUsingEncoding:NSUTF8StringEncoding];
    off_t offset=lseek(out,0,SEEK_CUR);
    if(!name.length || name.length>UINT16_MAX || offset<0 || (uint64_t)offset>UINT32_MAX || central.count>=UINT16_MAX)return @"ZIP32 limit exceeded (4 GiB / 65535 entries).";
    // Directories contain no data or descriptor. A trailing slash and the
    // central directory's Unix/DOS attributes let extractors restore empty ones.
    BOOL ok=HDLE(out,0x04034b50,4)&&HDLE(out,20,2)&&HDLE(out,0x800,2)&&HDLE(out,0,2)&&HDLE(out,0,2)&&HDLE(out,33,2)&&HDLE(out,0,4)&&HDLE(out,0,4)&&HDLE(out,0,4)&&HDLE(out,(uint32_t)name.length,2)&&HDLE(out,0,2)&&HDPut(out,name.bytes,name.length);
    if(!ok)return @"Cannot write ZIP directory entry.";
    [central addObject:@{@"name":name,@"crc":@0,@"size":@0,@"offset":@(offset),@"directory":@YES}];return nil;
}
static NSString *HDZipArchivePath(NSString *directory) {
    NSString *name=directory.lastPathComponent;
    NSData *bytes=[name dataUsingEncoding:NSUTF8StringEncoding];
    // Leave 45 bytes for .zip.UUID.tmp in the same directory. Hash the full
    // original leaf so different long names with an equal prefix stay distinct.
    if(bytes.length>210){
        const uint8_t *raw=bytes.bytes;NSUInteger length=140;
        while(length && (raw[length]&0xc0)==0x80)length--;
        NSString *prefix=[[NSString alloc] initWithBytes:raw length:length encoding:NSUTF8StringEncoding];
        unsigned char digest[CC_SHA256_DIGEST_LENGTH];CC_SHA256(bytes.bytes,(CC_LONG)bytes.length,digest);
        NSMutableString *shortened=[NSMutableString stringWithFormat:@"%@-",prefix];
        for(NSUInteger i=0;i<sizeof(digest);i++)[shortened appendFormat:@"%02x",(unsigned)digest[i]];
        name=shortened;
    }
    return [directory.stringByDeletingLastPathComponent stringByAppendingPathComponent:[name stringByAppendingString:@".zip"]];
}
BOOL HDWriteZipForDirectory(NSString *directory,NSString **zipPath,HDArchiveCancellation cancelled,NSError **error) {
    if(zipPath)*zipPath=nil;
    if(cancelled && cancelled()){if(error)*error=HDError(143,@"Export interrupted before ZIP creation.");return NO;}
    NSURL *root=[NSURL fileURLWithPath:directory isDirectory:YES];
    struct stat rootStat;
    if(lstat(root.path.fileSystemRepresentation,&rootStat)!=0 || !S_ISDIR(rootStat.st_mode)){
        if(error)*error=HDError(74,@"ZIP input must be an accessible directory without a final symlink.");return NO;
    }
    // The enumerator reports canonical paths (/var -> /private/var on macOS and iOS);
    // canonicalize the root too so the relative-path prefix check matches.
    char rootReal[PATH_MAX];
    if(!realpath(root.path.fileSystemRepresentation,rootReal)){if(error)*error=HDError(74,@(strerror(errno)));return NO;}
    root=[NSURL fileURLWithPath:@(rootReal) isDirectory:YES];
    NSString *dest=HDZipArchivePath(root.path);
    NSString *temp=[dest stringByAppendingFormat:@".%@.tmp",NSUUID.UUID.UUIDString];
    int out=open(temp.fileSystemRepresentation,O_WRONLY|O_CREAT|O_EXCL|O_CLOEXEC|O_NOFOLLOW,0644);
    if(out<0){if(error)*error=HDError(73,@(strerror(errno)));return NO;}
    NSMutableArray<NSDictionary *> *central=[NSMutableArray array];
    __block NSString *failure=nil;BOOL interrupted=NO;
    NSString *rootName=root.lastPathComponent;
    failure=HDZipDirectory(out,rootName,central);
    NSString *prefix=[root.path stringByAppendingString:@"/"];
    NSDirectoryEnumerator<NSURL *> *walk=[NSFileManager.defaultManager enumeratorAtURL:root includingPropertiesForKeys:nil options:0 errorHandler:^BOOL(NSURL *url,NSError *enumerationError){
        failure=[NSString stringWithFormat:@"Cannot enumerate ZIP input %@: %@",url.lastPathComponent,enumerationError.localizedDescription];return NO;
    }];
    if(!walk && !failure)failure=@"Cannot enumerate archive input.";
    for(NSURL *entry in walk) {
        if(failure)break;
        if(cancelled && cancelled()){interrupted=YES;failure=@"Export interrupted during ZIP creation.";break;}
        NSString *path=entry.path;struct stat st;
        if(![path hasPrefix:prefix]){failure=@"ZIP enumerator returned an unexpected path.";break;}
        NSString *rel=[path substringFromIndex:prefix.length];
        if(lstat(path.fileSystemRepresentation,&st)!=0){failure=@"Cannot stat archive input.";break;}
        if(S_ISDIR(st.st_mode)){
            failure=HDZipDirectory(out,[rootName stringByAppendingPathComponent:rel],central);
            if(failure)break;
            continue;
        }
        if(!S_ISREG(st.st_mode)){failure=@"ZIP input contains a symlink or special file.";break;}
        NSData *name=[[rootName stringByAppendingPathComponent:rel] dataUsingEncoding:NSUTF8StringEncoding];
        off_t offset=lseek(out,0,SEEK_CUR);
        if(!name.length || name.length>UINT16_MAX || st.st_size<0 || (uint64_t)st.st_size>UINT32_MAX || offset<0 || (uint64_t)offset>UINT32_MAX || central.count>=UINT16_MAX){failure=@"ZIP32 limit exceeded (4 GiB / 65535 entries).";break;}
        int in=open(path.fileSystemRepresentation,O_RDONLY|O_NOFOLLOW|O_CLOEXEC|O_NONBLOCK);
        if(in<0){failure=@"Cannot open archive input.";break;}
        struct stat opened;
        if(fstat(in,&opened)!=0 || !S_ISREG(opened.st_mode) || opened.st_dev!=st.st_dev || opened.st_ino!=st.st_ino || opened.st_size!=st.st_size){close(in);failure=@"Archive input changed.";break;}
        BOOL ok=HDLE(out,0x04034b50,4)&&HDLE(out,20,2)&&HDLE(out,0x808,2)&&HDLE(out,0,2)&&HDLE(out,0,2)&&HDLE(out,33,2)&&HDLE(out,0,4)&&HDLE(out,0,4)&&HDLE(out,0,4)&&HDLE(out,(uint32_t)name.length,2)&&HDLE(out,0,2)&&HDPut(out,name.bytes,name.length);
        uint8_t buffer[65536];uint64_t size=0,expected=(uint64_t)opened.st_size;uLong crc=crc32(0,Z_NULL,0);
        // Archive only the snapshot observed at open. A growing input must fail
        // without consuming newly appended bytes up to the ZIP32/deadline limit.
        while(ok && size<expected){
            if(cancelled && cancelled()){interrupted=YES;ok=NO;break;}
            ssize_t n=read(in,buffer,(size_t)MIN((uint64_t)sizeof(buffer),expected-size));
            if(n<0 && errno==EINTR)continue;if(n<=0){ok=NO;break;}
            size+=(uint64_t)n;crc=crc32(crc,buffer,(uInt)n);ok=HDPut(out,buffer,(size_t)n);
        }
        if(ok){
            char extra;ssize_t count;do{count=read(in,&extra,1);}while(count<0 && errno==EINTR);
            struct stat finished;
            ok=count==0 && fstat(in,&finished)==0 && finished.st_size==opened.st_size;
        }
        close(in);
        ok=ok&&size==(uint64_t)st.st_size&&HDLE(out,0x08074b50,4)&&HDLE(out,(uint32_t)crc,4)&&HDLE(out,(uint32_t)size,4)&&HDLE(out,(uint32_t)size,4);
        if(!ok){failure=interrupted?@"Export interrupted during ZIP creation.":@"Archive input changed or an I/O error occurred.";break;}
        [central addObject:@{@"name":name,@"crc":@(crc),@"size":@(size),@"offset":@(offset)}];
    }
    if(!failure && cancelled && cancelled()){interrupted=YES;failure=@"Export interrupted during ZIP creation.";}
    off_t start=lseek(out,0,SEEK_CUR);
    for(NSDictionary *entry in central) {
        if(failure)break;NSData *name=entry[@"name"];
        if(cancelled && cancelled()){interrupted=YES;failure=@"Export interrupted during ZIP creation.";break;}
        BOOL isDirectory=[entry[@"directory"] boolValue];
        uint32_t flags=isDirectory?0x800:0x808,attributes=isDirectory?((040755u<<16)|0x10u):(0100644u<<16);
        BOOL ok=HDLE(out,0x02014b50,4)&&HDLE(out,0x314,2)&&HDLE(out,20,2)&&HDLE(out,flags,2)&&HDLE(out,0,2)&&HDLE(out,0,2)&&HDLE(out,33,2)&&HDLE(out,[entry[@"crc"] unsignedIntValue],4)&&HDLE(out,[entry[@"size"] unsignedIntValue],4)&&HDLE(out,[entry[@"size"] unsignedIntValue],4)&&HDLE(out,(uint32_t)name.length,2)&&HDLE(out,0,2)&&HDLE(out,0,2)&&HDLE(out,0,2)&&HDLE(out,0,2)&&HDLE(out,attributes,4)&&HDLE(out,[entry[@"offset"] unsignedIntValue],4)&&HDPut(out,name.bytes,name.length);
        if(!ok)failure=@"Cannot write ZIP directory.";
    }
    off_t end=lseek(out,0,SEEK_CUR);
    if(!failure && (start<0 || end<start || (uint64_t)end>UINT32_MAX-22u))failure=@"ZIP32 archive exceeds 4 GiB.";
    if(!failure && !(HDLE(out,0x06054b50,4)&&HDLE(out,0,2)&&HDLE(out,0,2)&&HDLE(out,(uint32_t)central.count,2)&&HDLE(out,(uint32_t)central.count,2)&&HDLE(out,(uint32_t)(end-start),4)&&HDLE(out,(uint32_t)start,4)&&HDLE(out,0,2)&&fsync(out)==0))failure=@"Cannot finish ZIP archive.";
    if(close(out)!=0 && !failure)failure=@"Cannot close ZIP archive.";
    if(!failure && cancelled && cancelled()){interrupted=YES;failure=@"Export interrupted during ZIP creation.";}
    // link is exclusive: never replace an existing archive or follow a destination symlink.
    if(!failure && link(temp.fileSystemRepresentation,dest.fileSystemRepresentation)!=0)failure=@(strerror(errno));
    unlink(temp.fileSystemRepresentation);
    if(failure){if(error)*error=HDError(interrupted?143:74,failure);return NO;}
    if(zipPath)*zipPath=HDRealPath(dest);return YES;
}
