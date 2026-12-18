#import "HDumpDecrypt.h"
#import "HDumpFiles.h"
#import "HDumpProcess.h"
#import <dispatch/dispatch.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <libkern/OSByteOrder.h>
#include <limits.h>
#include <mach-o/fat.h>
#include <mach-o/loader.h>
#include <signal.h>
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/sysctl.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

// libproc is exported by libSystem but is absent from some iOS SDK header sets.
extern int proc_listpids(uint32_t,uint32_t,void *,int);
extern int proc_pidpath(int,void *,uint32_t);
#ifndef PROC_ALL_PIDS
#define PROC_ALL_PIDS 1
#endif
#ifndef PROC_PIDPATHINFO_MAXSIZE
#define PROC_PIDPATHINFO_MAXSIZE (4*PATH_MAX)
#endif

extern int mremap_encrypted(void *,size_t,uint32_t,uint32_t,uint32_t) __attribute__((weak_import));
extern int csops(pid_t,unsigned int,void *,size_t);
#define HD_CS_OPS_STATUS 0
#define HD_CS_DEBUGGED 0x10000000
// XNU bsd/sys/ptrace.h: PT_TRACE_ME is 0. That private header is absent
// from public iPhoneOS SDKs; use the syscall ABI without importing it.
#define HD_PT_TRACE_ME 0

static BOOL HDDecryptCancelled(void) {
    if(!HDInterrupted())return NO;
    errno=ECANCELED;return YES;
}
static double HDDecryptClock(void) {
    struct timespec time;
    if(clock_gettime(CLOCK_MONOTONIC,&time)!=0)return -1;
    return (double)time.tv_sec+(double)time.tv_nsec/1e9;
}

// The staged copy of an App Store binary is not a trusted main executable, so
// AMFI refuses an executable mmap with EPERM. A process carrying CS_DEBUGGED
// may map invalid pages; the dumpdecrypted/FLEXdecrypt trick is a forked child
// that declares itself traced (PT_TRACE_ME), which marks this process as its
// debugger.
static BOOL HDDecryptAllowExecutablePages(void) {
    if(HDDecryptCancelled())return NO;
    uint32_t flags=0;
    if(csops(getpid(),HD_CS_OPS_STATUS,&flags,sizeof(flags))!=0)return NO;
    if(flags&HD_CS_DEBUGGED)return !HDDecryptCancelled();
    double deadline=HDDecryptClock();if(deadline<0)return NO;deadline+=2;
    if(HDDecryptCancelled())return NO;
    pid_t child=fork();
    if(child<0)return NO;
    // No Objective-C/libdispatch work is safe in this forked child.
    if(child==0)_exit(syscall(SYS_ptrace,HD_PT_TRACE_ME,0,0,0)==0?0:1);
    int status=0,failure=0;BOOL reaped=NO;
    for(;;){
        if(HDDecryptCancelled()){failure=ECANCELED;break;}
        double now=HDDecryptClock();
        if(now<0){failure=errno;break;}
        if(now>=deadline){failure=ETIMEDOUT;break;}
        pid_t result=waitpid(child,&status,WNOHANG);
        if(result==child){
            reaped=WIFEXITED(status) || WIFSIGNALED(status);
            // A traced stop can be reported without WUNTRACED. It is not a
            // completed child, even if its parent already has CS_DEBUGGED.
            if(!reaped)failure=EIO;
            else if(!WIFEXITED(status) || WEXITSTATUS(status)!=0)failure=EPERM;
            break;
        }
        if(result<0){
            if(errno==EINTR)continue;
            failure=errno;reaped=failure==ECHILD;break;
        }
        struct timespec delay={.tv_sec=0,.tv_nsec=10000000};nanosleep(&delay,NULL);
    }
    if(!reaped){
        // Kill only this private child, never the supervisor's process group.
        kill(child,SIGKILL);
        for(;;){
            pid_t result=waitpid(child,&status,0);
            if(result<0 && errno==EINTR)continue;
            if(result==child && !WIFEXITED(status) && !WIFSIGNALED(status))continue;
            break;
        }
    }
    if(HDDecryptCancelled())return NO;
    if(failure){errno=failure;return NO;}
    flags=0;
    if(csops(getpid(),HD_CS_OPS_STATUS,&flags,sizeof(flags))!=0)return NO;
    if(HDDecryptCancelled())return NO;
    double now=HDDecryptClock();if(now<0)return NO;
    if(now>=deadline){errno=ETIMEDOUT;return NO;}
    if(!(flags&HD_CS_DEBUGGED)){errno=EPERM;return NO;}
    return YES;
}

int HDArm64SliceRank(uint32_t subtype) {
    static uint32_t device;static dispatch_once_t once;
    dispatch_once(&once, ^{
#if defined(__arm64e__)
        device=CPU_SUBTYPE_ARM64E;
#else
        device=CPU_SUBTYPE_ARM64_ALL;
#endif
        uint32_t value=0;size_t length=sizeof(value);
        if(sysctlbyname("hw.cpusubtype",&value,&length,NULL,0)==0 && length==sizeof(value))device=value & ~CPU_SUBTYPE_MASK;
    });
    subtype&=~CPU_SUBTYPE_MASK;
    if(subtype==CPU_SUBTYPE_ARM64E)return device==CPU_SUBTYPE_ARM64E?2:0;
    return subtype==CPU_SUBTYPE_ARM64_ALL || subtype==CPU_SUBTYPE_ARM64_V8?1:0;
}
static BOOL HDDecryptRead(int fd,void *buffer,size_t length,uint64_t offset) {
    uint8_t *p=buffer;
    while(length){if(HDDecryptCancelled())return NO;ssize_t n=pread(fd,p,MIN(length,(size_t)65536),(off_t)offset);if(n<0&&errno==EINTR)continue;if(n<=0){if(!n)errno=EIO;return NO;}p+=n;length-=(size_t)n;offset+=(uint64_t)n;}return YES;
}
static BOOL HDDecryptWrite(int fd,const void *buffer,size_t length,uint64_t offset) {
    const uint8_t *p=buffer;
    while(length){if(HDDecryptCancelled())return NO;ssize_t n=pwrite(fd,p,MIN(length,(size_t)65536),(off_t)offset);if(n<0&&errno==EINTR)continue;if(n<=0){if(!n)errno=EIO;return NO;}p+=n;length-=(size_t)n;offset+=(uint64_t)n;}return YES;
}
static BOOL HDDecryptCopy(int input,int output,uint64_t size) {
    uint8_t buffer[65536];uint64_t cursor=0;
    while(cursor<size){size_t length=(size_t)MIN((uint64_t)sizeof(buffer),size-cursor);
        if(!HDDecryptRead(input,buffer,length,cursor) || !HDDecryptWrite(output,buffer,length,cursor))return NO;cursor+=length;
    }return YES;
}
static BOOL HDDecryptCheckNotRunning(NSString *src,NSError **error) {
    char *source=realpath(HDHostPath(src).fileSystemRepresentation,NULL);
    if(!source){if(error)*error=HDError(65,[NSString stringWithFormat:@"Cannot resolve executable before --decrypt: %s",strerror(errno)]);return NO;}
    NSString *failure=nil;BOOL ok=NO;
    int size=proc_listpids(PROC_ALL_PIDS,0,NULL,0);
    for(int attempt=0;attempt<4;attempt++){
        if(HDDecryptCancelled())break;
        if(size<=0 || size>INT_MAX-256*(int)sizeof(pid_t))break;
        int capacity=size+256*(int)sizeof(pid_t);pid_t *pids=calloc(1,(size_t)capacity);
        if(!pids)break;
        int bytes=proc_listpids(PROC_ALL_PIDS,0,pids,capacity);
        if(bytes>=capacity){free(pids);size=capacity;continue;}
        if(bytes<=0){free(pids);break;}
        ok=YES;
        for(int i=0;i<bytes/(int)sizeof(pid_t);i++){
            if(HDDecryptCancelled()){ok=NO;break;}
            if(pids[i]<=0)continue;char path[PROC_PIDPATHINFO_MAXSIZE]={0};
            if(proc_pidpath(pids[i],path,sizeof(path))<=0)continue;
            path[sizeof(path)-1]='\0';
            char *executable=realpath(HDHostPath(@(path)).fileSystemRepresentation,NULL);
            BOOL match=executable && strcmp(source,executable)==0;free(executable);
            if(match){failure=[NSString stringWithFormat:@"%@ is running; quit it (or reboot userspace) before --decrypt.",src.lastPathComponent];ok=NO;break;}
        }
        free(pids);break;
    }
    free(source);
    if(!ok && error)*error=HDError(65,failure?:@"Cannot enumerate running executables before --decrypt; refusing decryption.");return ok;
}
// SC_Info contains regular files and directories only. Pin each directory and never follow links.
static BOOL HDDecryptCopySCInfo(int source,int destination,unsigned depth) {
    if(HDDecryptCancelled())return NO;
    if(depth>64){errno=ELOOP;return NO;}
    int scan=dup(source);if(scan<0)return NO;DIR *walk=fdopendir(scan);if(!walk){close(scan);return NO;}BOOL ok=YES;
    for(;;){
        if(HDDecryptCancelled()){ok=NO;break;}
        errno=0;struct dirent *entry=readdir(walk);if(!entry){if(errno)ok=NO;break;}
        const char *name=entry->d_name;if(strcmp(name,".")==0 || strcmp(name,"..")==0)continue;
        struct stat st;if(fstatat(source,name,&st,AT_SYMLINK_NOFOLLOW)!=0){ok=NO;break;}
        if(S_ISDIR(st.st_mode)){
            int input=openat(source,name,O_RDONLY|O_DIRECTORY|O_CLOEXEC|O_NOFOLLOW),output=-1;
            ok=input>=0 && mkdirat(destination,name,0700)==0;
            if(ok){output=openat(destination,name,O_RDONLY|O_DIRECTORY|O_CLOEXEC|O_NOFOLLOW);ok=output>=0 && fchown(output,0,0)==0 && fchmod(output,0700)==0 && HDDecryptCopySCInfo(input,output,depth+1);}
            int saved=errno;if(input>=0)close(input);if(output>=0)close(output);errno=saved;
        }else if(S_ISREG(st.st_mode)){
            int input=openat(source,name,O_RDONLY|O_CLOEXEC|O_NOFOLLOW|O_NONBLOCK),output=-1;
            ok=input>=0 && fstat(input,&st)==0 && S_ISREG(st.st_mode) && st.st_size>=0;
            if(ok){output=openat(destination,name,O_WRONLY|O_CREAT|O_EXCL|O_CLOEXEC|O_NOFOLLOW,0600);ok=output>=0 && fchown(output,0,0)==0 && fchmod(output,0600)==0 && HDDecryptCopy(input,output,(uint64_t)st.st_size);}
            int saved=errno;if(input>=0)close(input);if(output>=0 && close(output)!=0 && ok){saved=errno;ok=NO;}errno=saved;
        }else{errno=S_ISLNK(st.st_mode)?ELOOP:EINVAL;ok=NO;}
        if(!ok)break;
    }
    int saved=errno;closedir(walk);errno=saved;return ok;
}
static BOOL HDDecryptClearStage(int directory) {
    int scan=dup(directory);if(scan<0)return NO;DIR *walk=fdopendir(scan);if(!walk){close(scan);return NO;}BOOL ok=YES;
    for(;;){
        errno=0;struct dirent *entry=readdir(walk);if(!entry){if(errno)ok=NO;break;}
        const char *name=entry->d_name;if(strcmp(name,".")==0 || strcmp(name,"..")==0)continue;
        struct stat st;if(fstatat(directory,name,&st,AT_SYMLINK_NOFOLLOW)!=0){ok=NO;continue;}
        if(S_ISDIR(st.st_mode)){
            int child=openat(directory,name,O_RDONLY|O_DIRECTORY|O_CLOEXEC|O_NOFOLLOW);
            if(child<0){ok=NO;continue;}if(!HDDecryptClearStage(child))ok=NO;close(child);
            if(unlinkat(directory,name,AT_REMOVEDIR)!=0)ok=NO;
        }else if(unlinkat(directory,name,0)!=0)ok=NO;
    }
    closedir(walk);return ok;
}
BOOL HDDecryptMachO(NSString *src,NSString *dst,NSError **error) {
    if(geteuid()!=0){if(error)*error=HDError(77,@"FairPlay decryption requires the root supervisor (install hdump setuid root).");return NO;}
    if(HDDecryptCancelled()){if(error)*error=HDError(HDInterruptionStatus(),@"Export interrupted before FairPlay decryption.");return NO;}
    int input=-1,output=-1,parent=-1,stage=-1,sourceBundle=-1,stagedBundle=-1,scInfo=-1,stagedInfo=-1,stagedInput=-1,stagedOutput=-1;
    void *mapping=MAP_FAILED;size_t mapLength=0,cryptDelta=0;BOOL ok=NO,created=NO,stageCreated=NO;int permissionError=0;
    NSString *failure=@"Invalid or unsupported arm64/arm64e Mach-O.";
    NSString *bundle=nil,*stageName=nil;NSError *preflightError=nil;
    struct stat st;uint64_t base=0,sliceSize=0,fileSize=0,cryptField=0;uint32_t magic=0;
    struct mach_header_64 header={0};struct encryption_info_command_64 encryption={0};BOOL found=NO;
    @try{
        input=open(HDHostPath(src).fileSystemRepresentation,O_RDONLY|O_CLOEXEC|O_NONBLOCK);
        if(input<0){failure=[NSString stringWithFormat:@"Cannot open source: %s",strerror(errno)];goto finish;}
        if(fstat(input,&st)!=0 || !S_ISREG(st.st_mode) || st.st_size<(off_t)sizeof(header))goto finish;
        fileSize=sliceSize=(uint64_t)st.st_size;
        if(!HDDecryptRead(input,&magic,sizeof(magic),0))goto finish;
        if(magic==FAT_MAGIC || magic==FAT_CIGAM || magic==FAT_MAGIC_64 || magic==FAT_CIGAM_64){
            BOOL swap=magic==FAT_CIGAM || magic==FAT_CIGAM_64,wide=magic==FAT_MAGIC_64 || magic==FAT_CIGAM_64;
            uint32_t count=0;if(!HDDecryptRead(input,&count,sizeof(count),4))goto finish;if(swap)count=OSSwapInt32(count);
            size_t entrySize=wide?sizeof(struct fat_arch_64):sizeof(struct fat_arch);
            if(!count || count>64 || count>(fileSize-sizeof(struct fat_header))/entrySize)goto finish;
            int best=0;
            for(uint32_t i=0;i<count;i++){
                uint64_t cursor=sizeof(struct fat_header)+(uint64_t)i*entrySize,offset=0,size=0;uint32_t cpu=0,subtype=0;
                if(wide){
                    struct fat_arch_64 arch;if(!HDDecryptRead(input,&arch,sizeof(arch),cursor))goto finish;
                    cpu=swap?OSSwapInt32(arch.cputype):(uint32_t)arch.cputype;subtype=swap?OSSwapInt32(arch.cpusubtype):(uint32_t)arch.cpusubtype;
                    offset=swap?OSSwapInt64(arch.offset):arch.offset;size=swap?OSSwapInt64(arch.size):arch.size;
                }else{
                    struct fat_arch arch;if(!HDDecryptRead(input,&arch,sizeof(arch),cursor))goto finish;
                    cpu=swap?OSSwapInt32(arch.cputype):(uint32_t)arch.cputype;subtype=swap?OSSwapInt32(arch.cpusubtype):(uint32_t)arch.cpusubtype;
                    offset=swap?OSSwapInt32(arch.offset):arch.offset;size=swap?OSSwapInt32(arch.size):arch.size;
                }
                if(offset>fileSize || size>fileSize-offset)goto finish;
                int rank=cpu==CPU_TYPE_ARM64?HDArm64SliceRank(subtype):0;
                if(rank>best){if(size<sizeof(header) || offset<sizeof(struct fat_header)+(uint64_t)count*entrySize)goto finish;base=offset;sliceSize=size;best=rank;}
            }
            if(!best){failure=@"No arm64/arm64e slice matches this device.";goto finish;}
        }
        if(!HDDecryptRead(input,&header,sizeof(header),base) || header.magic!=MH_MAGIC_64 || header.cputype!=CPU_TYPE_ARM64 || !HDArm64SliceRank(header.cpusubtype))goto finish;
        {
            uint64_t cursor=sizeof(header),limit=cursor+header.sizeofcmds;
            if(limit>sliceSize || header.ncmds>65536 || header.ncmds>header.sizeofcmds/sizeof(struct load_command))goto finish;
            for(uint32_t i=0;i<header.ncmds;i++){
                struct load_command command;
                if(cursor+sizeof(command)>limit || !HDDecryptRead(input,&command,sizeof(command),base+cursor) || command.cmdsize<sizeof(command) || command.cmdsize%8 || command.cmdsize>limit-cursor)goto finish;
                if(command.cmd==LC_ENCRYPTION_INFO_64){
                    if(found || command.cmdsize<sizeof(encryption) || !HDDecryptRead(input,&encryption,sizeof(encryption),base+cursor))goto finish;
                    if(encryption.cryptoff>sliceSize || encryption.cryptsize>sliceSize-encryption.cryptoff || (encryption.cryptid && (!encryption.cryptsize || encryption.cryptoff<limit)))goto finish;
                    cryptField=base+cursor+offsetof(struct encryption_info_command_64,cryptid);found=YES;
                }else if(command.cmd==LC_ENCRYPTION_INFO)goto finish;
                cursor+=command.cmdsize;
            }
            if(cursor!=limit)goto finish;
        }
        // Pin a mobile-owned directory and create exclusively: never replace or follow an output link.
        parent=open(HDHostPath(dst.stringByDeletingLastPathComponent).fileSystemRepresentation,O_RDONLY|O_DIRECTORY|O_CLOEXEC|O_NOFOLLOW);
        if(parent<0 || fstat(parent,&st)!=0 || st.st_uid!=HD_MOBILE_UID || st.st_gid!=HD_MOBILE_GID){failure=@"Decrypted output parent must be a mobile:mobile directory without a final symlink.";goto finish;}
        if(found && encryption.cryptid){
            if(header.filetype==MH_EXECUTE && !HDDecryptCheckNotRunning(src,&preflightError))goto finish;
            bundle=HDHostPath(src).stringByDeletingLastPathComponent;
            while(bundle.length>1){
                NSString *extension=bundle.pathExtension.lowercaseString;
                if([extension isEqualToString:@"app"] || [extension isEqualToString:@"appex"])break;
                bundle=bundle.stringByDeletingLastPathComponent;
            }
            if(bundle.length<=1){failure=@"No enclosing .app or .appex bundle; --decrypt requires the bundle's SC_Info.";goto finish;}
            sourceBundle=open(bundle.fileSystemRepresentation,O_RDONLY|O_DIRECTORY|O_CLOEXEC|O_NOFOLLOW);
            if(sourceBundle<0){failure=[NSString stringWithFormat:@"Cannot open source bundle: %s",strerror(errno)];goto finish;}
            scInfo=openat(sourceBundle,"SC_Info",O_RDONLY|O_DIRECTORY|O_CLOEXEC|O_NOFOLLOW);
            if(scInfo<0){failure=errno==ENOENT?[NSString stringWithFormat:@"SC_Info is missing from %@; --decrypt requires the bundle's FairPlay metadata.",bundle]:[NSString stringWithFormat:@"Cannot open SC_Info in %@ (a directory without symlinks is required): %s",bundle,strerror(errno)];goto finish;}
            stageName=[@".stage-" stringByAppendingString:NSUUID.UUID.UUIDString];
            if(mkdirat(parent,stageName.fileSystemRepresentation,0700)!=0){failure=[NSString stringWithFormat:@"Cannot create decryption staging directory: %s",strerror(errno)];goto finish;}stageCreated=YES;
            stage=openat(parent,stageName.fileSystemRepresentation,O_RDONLY|O_DIRECTORY|O_CLOEXEC|O_NOFOLLOW);
            if(stage<0 || fstat(stage,&st)!=0 || st.st_uid!=0 || (st.st_mode&0777)!=0700 || fchown(stage,0,0)!=0 || fchmod(stage,0700)!=0){failure=@"Cannot secure root-owned 0700 decryption staging directory.";goto finish;}
            if(mkdirat(stage,bundle.lastPathComponent.fileSystemRepresentation,0700)!=0){failure=[NSString stringWithFormat:@"Cannot create staged bundle: %s",strerror(errno)];goto finish;}
            stagedBundle=openat(stage,bundle.lastPathComponent.fileSystemRepresentation,O_RDONLY|O_DIRECTORY|O_CLOEXEC|O_NOFOLLOW);
            if(stagedBundle<0 || fchown(stagedBundle,0,0)!=0 || fchmod(stagedBundle,0700)!=0){failure=@"Cannot secure staged bundle directory.";goto finish;}
            // Byte-copy into an exclusive new file: a fresh vnode, never a process's main binary.
            stagedOutput=openat(stagedBundle,src.lastPathComponent.fileSystemRepresentation,O_WRONLY|O_CREAT|O_EXCL|O_CLOEXEC|O_NOFOLLOW,0600);
            if(stagedOutput<0 || fchown(stagedOutput,0,0)!=0 || fchmod(stagedOutput,0600)!=0 || !HDDecryptCopy(input,stagedOutput,fileSize) || fsync(stagedOutput)!=0){failure=[NSString stringWithFormat:@"Cannot copy executable for decryption staging: %s",strerror(errno)];goto finish;}
            if(close(stagedOutput)!=0){stagedOutput=-1;failure=[NSString stringWithFormat:@"Cannot close staged executable: %s",strerror(errno)];goto finish;}stagedOutput=-1;
            if(mkdirat(stagedBundle,"SC_Info",0700)!=0){failure=[NSString stringWithFormat:@"Cannot create staged SC_Info: %s",strerror(errno)];goto finish;}
            stagedInfo=openat(stagedBundle,"SC_Info",O_RDONLY|O_DIRECTORY|O_CLOEXEC|O_NOFOLLOW);
            if(stagedInfo<0 || fchown(stagedInfo,0,0)!=0 || fchmod(stagedInfo,0700)!=0 || !HDDecryptCopySCInfo(scInfo,stagedInfo,0)){failure=[NSString stringWithFormat:@"Cannot stage SC_Info (only regular files and directories, no symlinks): %s",strerror(errno)];goto finish;}
            stagedInput=openat(stagedBundle,src.lastPathComponent.fileSystemRepresentation,O_RDONLY|O_CLOEXEC|O_NOFOLLOW|O_NONBLOCK);
            if(stagedInput<0){failure=[NSString stringWithFormat:@"Cannot open staged executable: %s",strerror(errno)];goto finish;}
            uint64_t offset=base+encryption.cryptoff,page=(uint64_t)getpagesize(),aligned=offset-offset%page;
            cryptDelta=(size_t)(offset-aligned);uint64_t length=cryptDelta+(uint64_t)encryption.cryptsize;
            if(length>SIZE_MAX-page+1)goto finish;
            mapLength=(size_t)((length+page-1)/page*page);
            if(HDDecryptCancelled())goto finish;
            // Mapping the installed MH_EXECUTE vnode here can panic PMAP_CS on RootHide/PPL.
            // The staged copy is not a trusted executable, so AMFI refuses PROT_EXEC with
            // EPERM until this process carries CS_DEBUGGED. vm_map_apple_protected (called
            // by mremap_encrypted) also requires VM_PROT_EXECUTE on the mapping, so a
            // read-only fallback cannot work.
            mapping=mmap(NULL,mapLength,PROT_READ|PROT_EXEC,MAP_PRIVATE,stagedInput,(off_t)aligned);
            if(mapping==MAP_FAILED){
                int saved=errno;failure=[NSString stringWithFormat:@"Cannot map encrypted pages: %s",strerror(saved)];
                if(saved!=EPERM)goto finish;
                if(!HDDecryptAllowExecutablePages()){permissionError=errno;goto finish;}
                if(HDDecryptCancelled())goto finish;
                mapping=mmap(NULL,mapLength,PROT_READ|PROT_EXEC,MAP_PRIVATE,stagedInput,(off_t)aligned);
                if(mapping==MAP_FAILED){failure=[NSString stringWithFormat:@"Cannot map encrypted pages: %s",strerror(errno)];goto finish;}
            }
            for(int attempt=0;;attempt++){
                if(HDDecryptCancelled())goto finish;
                int rc=mremap_encrypted?mremap_encrypted(mapping,mapLength,encryption.cryptid,(uint32_t)header.cputype,(uint32_t)header.cpusubtype):(int)syscall(489,mapping,mapLength,encryption.cryptid,(uint32_t)header.cputype,(uint32_t)header.cpusubtype);
                if(!rc)break;
                int saved=errno;failure=[NSString stringWithFormat:@"mremap_encrypted failed (rc=%d, cryptid=%u): %s",rc,encryption.cryptid,strerror(saved)];
                if(saved!=EPERM || attempt)goto finish;
                if(!HDDecryptAllowExecutablePages()){permissionError=errno;goto finish;}
            }
        }
        if(HDDecryptCancelled())goto finish;
        output=openat(parent,dst.lastPathComponent.fileSystemRepresentation,O_WRONLY|O_CREAT|O_EXCL|O_CLOEXEC|O_NOFOLLOW,0600);
        if(output<0){failure=[NSString stringWithFormat:@"Cannot create decrypted copy: %s",strerror(errno)];goto finish;}created=YES;
        {
            if(!HDDecryptCopy(stagedInput>=0?stagedInput:input,output,fileSize)){failure=[NSString stringWithFormat:@"Cannot copy source: %s",strerror(errno)];goto finish;}
            if(found && encryption.cryptid){
                uint64_t offset=base+encryption.cryptoff;uint32_t zero=0;
                if(!HDDecryptWrite(output,(const uint8_t *)mapping+cryptDelta,encryption.cryptsize,offset) || !HDDecryptWrite(output,&zero,sizeof(zero),cryptField)){failure=[NSString stringWithFormat:@"Cannot write decrypted pages: %s",strerror(errno)];goto finish;}
            }
        }
        if(HDDecryptCancelled())goto finish;
        if(fchown(output,HD_MOBILE_UID,HD_MOBILE_GID)!=0 || fchmod(output,0644)!=0 || fsync(output)!=0){failure=[NSString stringWithFormat:@"Cannot finish decrypted copy: %s",strerror(errno)];goto finish;}
        if(close(output)!=0){output=-1;failure=[NSString stringWithFormat:@"Cannot close decrypted copy: %s",strerror(errno)];goto finish;}output=-1;ok=YES;
    finish:;
    }@finally{
        if(HDInterrupted()){failure=@"Export interrupted during FairPlay decryption.";ok=NO;}
        if(mapping!=MAP_FAILED)munmap(mapping,mapLength);
        if(output>=0)close(output);if(stagedOutput>=0)close(stagedOutput);
        if(stagedInput>=0)close(stagedInput);if(stagedInfo>=0)close(stagedInfo);if(stagedBundle>=0)close(stagedBundle);
        if(scInfo>=0)close(scInfo);if(sourceBundle>=0)close(sourceBundle);if(input>=0)close(input);
        if(stageCreated){
            BOOL removed=stage<0 || HDDecryptClearStage(stage);
            if(unlinkat(parent,stageName.fileSystemRepresentation,AT_REMOVEDIR)!=0)removed=NO;
            if(!removed){failure=@"Cannot remove private decryption staging directory.";ok=NO;}
        }
        if(stage>=0)close(stage);
        if(!ok && created)unlinkat(parent,dst.lastPathComponent.fileSystemRepresentation,0);
        if(parent>=0)close(parent);
    }
    if(!ok && error){
        NSInteger code=permissionError?(permissionError==ETIMEDOUT?124:permissionError==EPERM?77:71):65;
        if(permissionError)failure=[failure stringByAppendingFormat:@"; debug permission setup failed: %s",strerror(permissionError)];
        *error=HDInterrupted()?HDError(HDInterruptionStatus(),failure):(preflightError?:HDError(code,[NSString stringWithFormat:@"FairPlay decryption failed for %@: %@",src,failure]));
    }
    return ok;
}
