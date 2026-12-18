#import "HDumpDecrypt.h"
#import "HDumpFiles.h"
#import "HDumpLaunch.h"
#import "HDumpProcess.h"
#import <dispatch/dispatch.h>
#include <errno.h>
#include <fcntl.h>
#include <libkern/OSByteOrder.h>
#include <mach-o/fat.h>
#include <mach-o/loader.h>
#include <mach/mach.h>
#include <mach/mach_error.h>
// iOS SDKs mark <mach/mach_vm.h> unsupported; declare the two MIG calls used here.
extern kern_return_t mach_vm_region_recurse(vm_map_t,mach_vm_address_t *,mach_vm_size_t *,natural_t *,vm_region_recurse_info_t,mach_msg_type_number_t *);
extern kern_return_t mach_vm_read_overwrite(vm_map_t,mach_vm_address_t,mach_vm_size_t,mach_vm_address_t,mach_vm_size_t *);
#include <signal.h>
#include <spawn.h>
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/sysctl.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

static BOOL HDDecryptCancelled(void) {
    if(!HDInterrupted())return NO;
    errno=ECANCELED;return YES;
}
static double HDDecryptClock(void) {
    struct timespec time;
    if(clock_gettime(CLOCK_MONOTONIC,&time)!=0)return -1;
    return (double)time.tv_sec+(double)time.tv_nsec/1e9;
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
    uint8_t *cursor=buffer;
    while(length){if(HDDecryptCancelled())return NO;ssize_t count=pread(fd,cursor,MIN(length,(size_t)65536),(off_t)offset);if(count<0&&errno==EINTR)continue;if(count<=0){if(!count)errno=EIO;return NO;}cursor+=count;length-=(size_t)count;offset+=(uint64_t)count;}return YES;
}
static BOOL HDDecryptWrite(int fd,const void *buffer,size_t length,uint64_t offset) {
    const uint8_t *cursor=buffer;
    while(length){if(HDDecryptCancelled())return NO;ssize_t count=pwrite(fd,cursor,MIN(length,(size_t)65536),(off_t)offset);if(count<0&&errno==EINTR)continue;if(count<=0){if(!count)errno=EIO;return NO;}cursor+=count;length-=(size_t)count;offset+=(uint64_t)count;}return YES;
}
static BOOL HDDecryptCopy(int input,int output,uint64_t size) {
    uint8_t buffer[65536];uint64_t cursor=0;
    while(cursor<size){size_t length=(size_t)MIN((uint64_t)sizeof(buffer),size-cursor);
        if(!HDDecryptRead(input,buffer,length,cursor) || !HDDecryptWrite(output,buffer,length,cursor))return NO;cursor+=length;
    }return YES;
}
static NSString *HDDecryptMainBundleID(NSString *source) {
    NSString *bundleID=HDAppBundleIDForExecutable(source);
    if(!bundleID)return nil;
    NSString *executable=HDHostPath(source);
    NSDictionary *info=[NSDictionary dictionaryWithContentsOfFile:[executable.stringByDeletingLastPathComponent stringByAppendingPathComponent:@"Info.plist"]];
    id name=info[@"CFBundleExecutable"];
    return [name isKindOfClass:NSString.class] && [name isEqualToString:executable.lastPathComponent]?bundleID:nil;
}
static BOOL HDDecryptImageMatches(const uint8_t *bytes,size_t length,const struct mach_header_64 *source,const uint8_t uuid[16]) {
    struct mach_header_64 header;
    if(length<sizeof(header))return NO;
    memcpy(&header,bytes,sizeof(header));
    if(header.magic!=MH_MAGIC_64 || header.cputype!=source->cputype ||
       ((uint32_t)header.cpusubtype & ~CPU_SUBTYPE_MASK)!=((uint32_t)source->cpusubtype & ~CPU_SUBTYPE_MASK) ||
       header.ncmds>65536 || header.ncmds>header.sizeofcmds/sizeof(struct load_command))return NO;
    uint64_t cursor=sizeof(header),limit=cursor+(uint64_t)header.sizeofcmds;
    for(uint32_t index=0;index<header.ncmds;index++){
        struct load_command command;
        if(cursor>length || sizeof(command)>length-cursor || sizeof(command)>limit-cursor)return NO;
        memcpy(&command,bytes+cursor,sizeof(command));
        if(command.cmdsize<sizeof(command) || command.cmdsize%4 || command.cmdsize>limit-cursor || command.cmdsize>length-cursor)return NO;
        if(command.cmd==LC_UUID){
            struct uuid_command identifier;
            if(command.cmdsize<sizeof(identifier))return NO;
            memcpy(&identifier,bytes+cursor,sizeof(identifier));
            return memcmp(identifier.uuid,uuid,sizeof(identifier.uuid))==0;
        }
        cursor+=command.cmdsize;
    }
    return NO;
}
static kern_return_t HDDecryptFindImage(task_t task,const struct mach_header_64 *header,const uint8_t uuid[16],double deadline,mach_vm_address_t *base,BOOL *found) {
    mach_vm_address_t address=0;natural_t depth=0;uint8_t bytes[0x4000];*found=NO;
    for(;;){
        if(HDDecryptCancelled())return KERN_ABORTED;
        double now=HDDecryptClock();if(now<0)return KERN_FAILURE;if(now>=deadline)return KERN_OPERATION_TIMED_OUT;
        mach_vm_size_t size=0;vm_region_submap_info_data_64_t info={0};
        mach_msg_type_number_t count=VM_REGION_SUBMAP_INFO_COUNT_64;
        kern_return_t result=mach_vm_region_recurse(task,&address,&size,&depth,(vm_region_recurse_info_t)&info,&count);
        if(result==KERN_INVALID_ADDRESS){if(depth){depth--;continue;}return KERN_SUCCESS;}
        if(result!=KERN_SUCCESS)return result;
        if(info.is_submap){if(depth==UINT32_MAX)return KERN_INVALID_ARGUMENT;depth++;continue;}
        mach_vm_size_t copied=0,length=MIN(size,(mach_vm_size_t)sizeof(bytes));
        if(length>=sizeof(struct mach_header_64) &&
           mach_vm_read_overwrite(task,address,length,(mach_vm_address_t)(uintptr_t)bytes,&copied)==KERN_SUCCESS &&
           HDDecryptImageMatches(bytes,(size_t)copied,header,uuid)){
            *base=address;*found=YES;return KERN_SUCCESS;
        }
        if(!size || size>UINT64_MAX-address)return KERN_SUCCESS;
        address+=size;
    }
}
BOOL HDDecryptMachO(NSString *src,NSString *dst,NSError **error) {
    if(geteuid()!=0){if(error)*error=HDError(77,@"FairPlay decryption requires the root supervisor (install hdump setuid root).");return NO;}
    if(HDDecryptCancelled()){if(error)*error=HDError(HDInterruptionStatus(),@"Export interrupted before FairPlay decryption.");return NO;}
    int input=-1,output=-1,parent=-1;pid_t pid=0;task_t task=MACH_PORT_NULL;
    BOOL ok=NO,created=NO,spawned=NO,found=NO,hasUUID=NO,hasText=NO;
    NSInteger failureCode=65;NSString *failure=@"Invalid or unsupported arm64/arm64e Mach-O.";NSError *launchError=nil;
    struct stat status;uint64_t sliceOffset=0,sliceSize=0,fileSize=0,cryptField=0;uint32_t magic=0;
    struct mach_header_64 header={0};struct encryption_info_command_64 encryption={0};uint8_t uuid[16]={0};
    struct segment_command_64 *segments=NULL,text={0},encrypted={0};uint32_t segmentCount=0;
    mach_vm_address_t imageBase=0,cryptAddress=0;uint8_t *buffer=NULL;
    @try{
        input=open(HDHostPath(src).fileSystemRepresentation,O_RDONLY|O_CLOEXEC|O_NONBLOCK);
        if(input<0){failure=[NSString stringWithFormat:@"Cannot open source: %s",strerror(errno)];goto finish;}
        if(fstat(input,&status)!=0 || !S_ISREG(status.st_mode) || status.st_size<(off_t)sizeof(header))goto finish;
        fileSize=sliceSize=(uint64_t)status.st_size;
        if(!HDDecryptRead(input,&magic,sizeof(magic),0))goto finish;
        if(magic==FAT_MAGIC || magic==FAT_CIGAM || magic==FAT_MAGIC_64 || magic==FAT_CIGAM_64){
            BOOL swap=magic==FAT_CIGAM || magic==FAT_CIGAM_64,wide=magic==FAT_MAGIC_64 || magic==FAT_CIGAM_64;
            uint32_t count=0;if(!HDDecryptRead(input,&count,sizeof(count),4))goto finish;if(swap)count=OSSwapInt32(count);
            size_t entrySize=wide?sizeof(struct fat_arch_64):sizeof(struct fat_arch);
            if(!count || count>64 || count>(fileSize-sizeof(struct fat_header))/entrySize)goto finish;
            int best=0;
            for(uint32_t index=0;index<count;index++){
                uint64_t cursor=sizeof(struct fat_header)+(uint64_t)index*entrySize,offset=0,size=0;uint32_t cpu=0,subtype=0;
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
                if(rank>best){if(size<sizeof(header) || offset<sizeof(struct fat_header)+(uint64_t)count*entrySize)goto finish;sliceOffset=offset;sliceSize=size;best=rank;}
            }
            if(!best){failure=@"No arm64/arm64e slice matches this device.";goto finish;}
        }
        if(!HDDecryptRead(input,&header,sizeof(header),sliceOffset) || header.magic!=MH_MAGIC_64 || header.cputype!=CPU_TYPE_ARM64 || !HDArm64SliceRank(header.cpusubtype))goto finish;
        {
            uint64_t cursor=sizeof(header),limit=cursor+(uint64_t)header.sizeofcmds;
            if(limit>sliceSize || header.ncmds>65536 || header.ncmds>header.sizeofcmds/sizeof(struct load_command))goto finish;
            if(header.ncmds){segments=calloc(header.ncmds,sizeof(*segments));if(!segments){failure=@"Cannot allocate Mach-O segment table.";goto finish;}}
            for(uint32_t index=0;index<header.ncmds;index++){
                struct load_command command;
                if(cursor+sizeof(command)>limit || !HDDecryptRead(input,&command,sizeof(command),sliceOffset+cursor) || command.cmdsize<sizeof(command) || command.cmdsize%4 || command.cmdsize>limit-cursor)goto finish;
                if(command.cmd==LC_ENCRYPTION_INFO_64 || command.cmd==LC_ENCRYPTION_INFO){
                    if(found)goto finish;
                    if(command.cmd==LC_ENCRYPTION_INFO_64){
                        if(command.cmdsize<sizeof(encryption) || !HDDecryptRead(input,&encryption,sizeof(encryption),sliceOffset+cursor))goto finish;
                    }else{
                        struct encryption_info_command narrow;
                        if(command.cmdsize<sizeof(narrow) || !HDDecryptRead(input,&narrow,sizeof(narrow),sliceOffset+cursor))goto finish;
                        encryption.cryptoff=narrow.cryptoff;encryption.cryptsize=narrow.cryptsize;encryption.cryptid=narrow.cryptid;
                    }
                    if(encryption.cryptoff>sliceSize || encryption.cryptsize>sliceSize-encryption.cryptoff || (encryption.cryptid && (!encryption.cryptsize || encryption.cryptoff<limit)))goto finish;
                    cryptField=sliceOffset+cursor+offsetof(struct encryption_info_command,cryptid);found=YES;
                }else if(command.cmd==LC_UUID){
                    struct uuid_command identifier;
                    if(hasUUID || command.cmdsize<sizeof(identifier) || !HDDecryptRead(input,&identifier,sizeof(identifier),sliceOffset+cursor))goto finish;
                    memcpy(uuid,identifier.uuid,sizeof(uuid));hasUUID=YES;
                }else if(command.cmd==LC_SEGMENT_64){
                    struct segment_command_64 segment;
                    if(command.cmdsize<sizeof(segment) || !HDDecryptRead(input,&segment,sizeof(segment),sliceOffset+cursor))goto finish;
                    if(segment.nsects>(command.cmdsize-sizeof(segment))/sizeof(struct section_64) || segment.fileoff>sliceSize || segment.filesize>sliceSize-segment.fileoff || segment.vmsize>UINT64_MAX-segment.vmaddr)goto finish;
                    segments[segmentCount++]=segment;
                    if(strncmp(segment.segname,SEG_TEXT,sizeof(segment.segname))==0){if(hasText)goto finish;text=segment;hasText=YES;}
                }
                cursor+=command.cmdsize;
            }
            if(cursor!=limit)goto finish;
        }
        parent=open(HDHostPath(dst.stringByDeletingLastPathComponent).fileSystemRepresentation,O_RDONLY|O_DIRECTORY|O_CLOEXEC|O_NOFOLLOW);
        if(parent<0 || fstat(parent,&status)!=0 || status.st_uid!=HD_MOBILE_UID || status.st_gid!=HD_MOBILE_GID){failure=@"Decrypted output parent must be a mobile:mobile directory without a final symlink.";goto finish;}
        if(found && encryption.cryptid){
            if(!hasUUID || !hasText || text.fileoff!=0){failure=@"Encrypted Mach-O requires LC_UUID and a file-backed __TEXT header.";goto finish;}
            BOOL hasEncrypted=NO;
            for(uint32_t index=0;index<segmentCount;index++){
                struct segment_command_64 segment=segments[index];
                if(encryption.cryptoff<segment.fileoff || encryption.cryptoff-segment.fileoff>=segment.filesize)continue;
                uint64_t delta=encryption.cryptoff-segment.fileoff;
                if(hasEncrypted || encryption.cryptsize>segment.filesize-delta || delta>segment.vmsize || encryption.cryptsize>segment.vmsize-delta)goto finish;
                encrypted=segment;hasEncrypted=YES;
            }
            if(!hasEncrypted || encrypted.vmaddr<text.vmaddr){failure=@"Encrypted range has no supported Mach-O segment.";goto finish;}
            if(HDDecryptCancelled())goto finish;
            {
                NSString *bundleID=HDDecryptMainBundleID(src);
                if(bundleID){if(!HDLaunchApplicationSuspended(bundleID,&pid,&launchError))goto finish;}
                else{
                    NSString *executable=HDHostPath(src);
                    char *arguments[]={(char *)executable.fileSystemRepresentation,NULL};
                    char *environment[]={(char *)"PATH=/usr/bin:/bin",NULL};
                    posix_spawnattr_t attributes;int result=posix_spawnattr_init(&attributes);
                    if(!result){
                        result=posix_spawnattr_setflags(&attributes,POSIX_SPAWN_START_SUSPENDED);
                        if(!result){if(HDDecryptCancelled())result=ECANCELED;else result=posix_spawn(&pid,executable.fileSystemRepresentation,NULL,&attributes,arguments,environment);}
                        posix_spawnattr_destroy(&attributes);
                    }
                    if(result){failure=[NSString stringWithFormat:@"Cannot spawn suspended executable: %s (rc=%d)",strerror(result),result];goto finish;}
                    spawned=YES;
                }
            }
            if(HDDecryptCancelled())goto finish;
            if(pid<=0){failure=@"Suspended launch did not return a process ID.";goto finish;}
            {
                kern_return_t result=task_for_pid(mach_task_self(),pid,&task);
                if(result!=KERN_SUCCESS){failureCode=77;failure=[NSString stringWithFormat:@"task_for_pid(%d) failed: %s (%d)",pid,mach_error_string(result),result];goto finish;}
                double deadline=HDDecryptClock();if(deadline<0){failure=@"Cannot read the image discovery clock.";goto finish;}deadline+=15.0;
                for(;;){
                    BOOL imageFound=NO;
                    result=HDDecryptFindImage(task,&header,uuid,deadline,&imageBase,&imageFound);
                    if(result!=KERN_SUCCESS){failureCode=result==KERN_OPERATION_TIMED_OUT?124:65;failure=[NSString stringWithFormat:@"Cannot locate suspended Mach-O image: %s (%d)",mach_error_string(result),result];goto finish;}
                    if(imageFound)break;
                    if(HDDecryptCancelled())goto finish;
                    double now=HDDecryptClock();if(now<0){failure=@"Cannot read the image discovery clock.";goto finish;}
                    if(now>=deadline){failureCode=124;failure=@"Timed out after 15 seconds locating the suspended image with the source UUID.";goto finish;}
                    struct timespec delay={.tv_sec=0,.tv_nsec=50000000};nanosleep(&delay,NULL);
                }
            }
            {
                uint64_t relative=encrypted.vmaddr-text.vmaddr,delta=encryption.cryptoff-encrypted.fileoff;
                if(delta>UINT64_MAX-relative || relative+delta>UINT64_MAX-imageBase || encryption.cryptsize>UINT64_MAX-(imageBase+relative+delta)){failure=@"Encrypted task address overflows.";goto finish;}
                cryptAddress=imageBase+relative+delta;
            }
            buffer=malloc(1024*1024);if(!buffer){failure=@"Cannot allocate decrypted page buffer.";goto finish;}
        }
        if(HDDecryptCancelled())goto finish;
        output=openat(parent,dst.lastPathComponent.fileSystemRepresentation,O_WRONLY|O_CREAT|O_EXCL|O_CLOEXEC|O_NOFOLLOW,0600);
        if(output<0){failure=[NSString stringWithFormat:@"Cannot create decrypted copy: %s",strerror(errno)];goto finish;}created=YES;
        if(!HDDecryptCopy(input,output,fileSize)){failure=[NSString stringWithFormat:@"Cannot copy source: %s",strerror(errno)];goto finish;}
        if(found && encryption.cryptid){
            uint64_t cursor=0;
            while(cursor<encryption.cryptsize){
                if(HDDecryptCancelled())goto finish;
                mach_vm_size_t length=MIN((uint64_t)(1024*1024),(uint64_t)encryption.cryptsize-cursor),copied=0;
                kern_return_t result=mach_vm_read_overwrite(task,cryptAddress+cursor,length,(mach_vm_address_t)(uintptr_t)buffer,&copied);
                if(result!=KERN_SUCCESS || copied!=length){failure=[NSString stringWithFormat:@"Cannot read decrypted pages: %s (%d), read %llu of %llu bytes",mach_error_string(result),result,(unsigned long long)copied,(unsigned long long)length];goto finish;}
                if(!HDDecryptWrite(output,buffer,(size_t)length,sliceOffset+encryption.cryptoff+cursor)){failure=[NSString stringWithFormat:@"Cannot write decrypted pages: %s",strerror(errno)];goto finish;}
                cursor+=length;
            }
            uint32_t zero=0;
            if(!HDDecryptWrite(output,&zero,sizeof(zero),cryptField)){failure=[NSString stringWithFormat:@"Cannot clear cryptid: %s",strerror(errno)];goto finish;}
        }
        if(HDDecryptCancelled())goto finish;
        if(fchown(output,HD_MOBILE_UID,HD_MOBILE_GID)!=0 || fchmod(output,0644)!=0 || fsync(output)!=0){failure=[NSString stringWithFormat:@"Cannot finish decrypted copy: %s",strerror(errno)];goto finish;}
        if(close(output)!=0){output=-1;failure=[NSString stringWithFormat:@"Cannot close decrypted copy: %s",strerror(errno)];goto finish;}output=-1;ok=YES;
    finish:;
    }@catch(NSException *exception){
        failure=[NSString stringWithFormat:@"Suspended decryption raised %@: %@",exception.name,exception.reason];ok=NO;
    }@finally{
        if(pid>0){kill(pid,SIGKILL);if(spawned){int childStatus=0;while(waitpid(pid,&childStatus,0)<0 && errno==EINTR){}}}
        if(task!=MACH_PORT_NULL)mach_port_deallocate(mach_task_self(),task);
        if(HDInterrupted()){failure=@"Export interrupted during FairPlay decryption.";ok=NO;}
        free(buffer);free(segments);
        if(output>=0)close(output);if(input>=0)close(input);
        if(!ok && created)unlinkat(parent,dst.lastPathComponent.fileSystemRepresentation,0);
        if(parent>=0)close(parent);
    }
    if(!ok && error)*error=HDInterrupted()?HDError(HDInterruptionStatus(),failure):(launchError?:HDError(failureCode,[NSString stringWithFormat:@"FairPlay decryption failed for %@: %@",src,failure]));
    return ok;
}
