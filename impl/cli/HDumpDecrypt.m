#import "HDumpDecrypt.h"
#import "HDumpFiles.h"
#import <dispatch/dispatch.h>
#include <errno.h>
#include <fcntl.h>
#include <libkern/OSByteOrder.h>
#include <mach-o/fat.h>
#include <mach-o/loader.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <sys/sysctl.h>
#include <unistd.h>

extern int mremap_encrypted(void *,size_t,uint32_t,uint32_t,uint32_t) __attribute__((weak_import));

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
    while(length){ssize_t n=pread(fd,p,length,(off_t)offset);if(n<0&&errno==EINTR)continue;if(n<=0){if(!n)errno=EIO;return NO;}p+=n;length-=(size_t)n;offset+=(uint64_t)n;}return YES;
}
static BOOL HDDecryptWrite(int fd,const void *buffer,size_t length,uint64_t offset) {
    const uint8_t *p=buffer;
    while(length){ssize_t n=pwrite(fd,p,length,(off_t)offset);if(n<0&&errno==EINTR)continue;if(n<=0){if(!n)errno=EIO;return NO;}p+=n;length-=(size_t)n;offset+=(uint64_t)n;}return YES;
}
BOOL HDDecryptMachO(NSString *src,NSString *dst,NSError **error) {
    if(geteuid()!=0){if(error)*error=HDError(77,@"FairPlay decryption requires the root supervisor (install hdump setuid root).");return NO;}
    int input=-1,output=-1,parent=-1;void *mapping=MAP_FAILED;size_t mapLength=0,cryptDelta=0;BOOL ok=NO,created=NO;
    NSString *failure=@"Invalid or unsupported arm64/arm64e Mach-O.";
    struct stat st;uint64_t base=0,sliceSize=0,fileSize=0,cryptField=0;uint32_t magic=0;
    struct mach_header_64 header={0};struct encryption_info_command_64 encryption={0};BOOL found=NO;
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
    if(found && encryption.cryptid){
        uint64_t offset=base+encryption.cryptoff,page=(uint64_t)getpagesize(),aligned=offset-offset%page;
        cryptDelta=(size_t)(offset-aligned);uint64_t length=cryptDelta+(uint64_t)encryption.cryptsize;
        if(length>SIZE_MAX-page+1)goto finish;
        mapLength=(size_t)((length+page-1)/page*page);
        mapping=mmap(NULL,mapLength,PROT_READ|PROT_EXEC,MAP_PRIVATE,input,(off_t)aligned);
        if(mapping==MAP_FAILED){failure=[NSString stringWithFormat:@"Cannot map encrypted pages: %s",strerror(errno)];goto finish;}
        int rc=mremap_encrypted?mremap_encrypted(mapping,mapLength,encryption.cryptid,(uint32_t)header.cputype,(uint32_t)header.cpusubtype):(int)syscall(489,mapping,mapLength,encryption.cryptid,(uint32_t)header.cputype,(uint32_t)header.cpusubtype);
        if(rc!=0){failure=[NSString stringWithFormat:@"mremap_encrypted failed (rc=%d, cryptid=%u): %s",rc,encryption.cryptid,strerror(errno)];goto finish;}
    }
    // Pin a mobile-owned directory and create exclusively: never replace or follow an output link.
    parent=open(HDHostPath(dst.stringByDeletingLastPathComponent).fileSystemRepresentation,O_RDONLY|O_DIRECTORY|O_CLOEXEC|O_NOFOLLOW);
    if(parent<0 || fstat(parent,&st)!=0 || st.st_uid!=HD_MOBILE_UID || st.st_gid!=HD_MOBILE_GID){failure=@"Decrypted output parent must be a mobile:mobile directory without a final symlink.";goto finish;}
    output=openat(parent,dst.lastPathComponent.fileSystemRepresentation,O_WRONLY|O_CREAT|O_EXCL|O_CLOEXEC|O_NOFOLLOW,0600);
    if(output<0){failure=[NSString stringWithFormat:@"Cannot create decrypted copy: %s",strerror(errno)];goto finish;}created=YES;
    {
        uint8_t buffer[65536];uint64_t cursor=0;
        while(cursor<fileSize){size_t length=(size_t)MIN((uint64_t)sizeof(buffer),fileSize-cursor);
            if(!HDDecryptRead(input,buffer,length,cursor) || !HDDecryptWrite(output,buffer,length,cursor)){failure=[NSString stringWithFormat:@"Cannot copy source: %s",strerror(errno)];goto finish;}cursor+=length;
        }
        if(found && encryption.cryptid){
            uint64_t offset=base+encryption.cryptoff;uint32_t zero=0;
            if(!HDDecryptWrite(output,(const uint8_t *)mapping+cryptDelta,encryption.cryptsize,offset) || !HDDecryptWrite(output,&zero,sizeof(zero),cryptField)){failure=[NSString stringWithFormat:@"Cannot write decrypted pages: %s",strerror(errno)];goto finish;}
        }
    }
    if(fchown(output,HD_MOBILE_UID,HD_MOBILE_GID)!=0 || fchmod(output,0644)!=0 || fsync(output)!=0){failure=[NSString stringWithFormat:@"Cannot finish decrypted copy: %s",strerror(errno)];goto finish;}
    if(close(output)!=0){output=-1;failure=[NSString stringWithFormat:@"Cannot close decrypted copy: %s",strerror(errno)];goto finish;}output=-1;ok=YES;
finish:
    if(mapping!=MAP_FAILED)munmap(mapping,mapLength);
    if(output>=0)close(output);
    if(!ok && created)unlinkat(parent,dst.lastPathComponent.fileSystemRepresentation,0);
    if(parent>=0)close(parent);if(input>=0)close(input);
    if(!ok && error)*error=HDError(65,[NSString stringWithFormat:@"FairPlay decryption failed for %@: %@",src,failure]);return ok;
}
