#import <Foundation/Foundation.h>
#import "HDumpModel.h"
#import "HDumpFiles.h"
#include <libkern/OSByteOrder.h>
#include <mach-o/fat.h>
#include <mach-o/loader.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

// Host fixtures use real files and the production inspector. Only filesystem-view
// translation and device subtype selection are substituted; no iOS binary is run.
static BOOL arm64eDevice=YES;
int HDArm64SliceRank(uint32_t subtype) {
    subtype&=~CPU_SUBTYPE_MASK;
    if(subtype==CPU_SUBTYPE_ARM64E)return arm64eDevice?2:0;
    return subtype==CPU_SUBTYPE_ARM64_ALL || subtype==CPU_SUBTYPE_ARM64_V8?1:0;
}
NSError *HDError(NSInteger code,NSString *message) {return [NSError errorWithDomain:@"HeaderDump" code:code userInfo:@{NSLocalizedDescriptionKey:message}];}
NSString *HDHostPath(NSString *path) {return path;}
NSString *HDRealPath(NSString *path) {return path;}
NSString *HDJBPath(const char *path) {(void)path;return nil;}

static NSUInteger failures;
static void Check(BOOL ok,NSString *message) {if(!ok){fprintf(stderr,"FAIL %s\n",message.UTF8String);failures++;}}
static NSMutableData *Thin(cpu_subtype_t subtype,uint32_t cryptid) {
    struct mach_header_64 header={.magic=MH_MAGIC_64,.cputype=CPU_TYPE_ARM64,.cpusubtype=subtype,.filetype=MH_EXECUTE,.ncmds=1,.sizeofcmds=sizeof(struct encryption_info_command_64)};
    struct encryption_info_command_64 encryption={.cmd=LC_ENCRYPTION_INFO_64,.cmdsize=sizeof(encryption),.cryptoff=0x100,.cryptsize=0x100,.cryptid=cryptid};
    NSMutableData *data=[NSMutableData dataWithLength:0x200];
    memcpy(data.mutableBytes,&header,sizeof(header));memcpy((char *)data.mutableBytes+sizeof(header),&encryption,sizeof(encryption));return data;
}
static NSMutableData *Fat(void) {
    struct fat_header header={.magic=OSSwapHostToBigInt32(FAT_MAGIC),.nfat_arch=OSSwapHostToBigInt32(2)};
    struct fat_arch entries[2]={
        {.cputype=OSSwapHostToBigInt32(CPU_TYPE_ARM64),.cpusubtype=OSSwapHostToBigInt32(CPU_SUBTYPE_ARM64_ALL),.offset=OSSwapHostToBigInt32(0x1000),.size=OSSwapHostToBigInt32(0x200),.align=OSSwapHostToBigInt32(12)},
        {.cputype=OSSwapHostToBigInt32(CPU_TYPE_ARM64),.cpusubtype=OSSwapHostToBigInt32(CPU_SUBTYPE_ARM64E),.offset=OSSwapHostToBigInt32(0x2000),.size=OSSwapHostToBigInt32(0x200),.align=OSSwapHostToBigInt32(12)},
    };
    NSMutableData *data=[NSMutableData dataWithLength:0x2200];
    memcpy(data.mutableBytes,&header,sizeof(header));memcpy((char *)data.mutableBytes+sizeof(header),entries,sizeof(entries));
    memcpy((char *)data.mutableBytes+0x1000,Thin(CPU_SUBTYPE_ARM64_ALL,0).bytes,0x200);
    memcpy((char *)data.mutableBytes+0x2000,Thin(CPU_SUBTYPE_ARM64E,1).bytes,0x200);return data;
}
static void Reject(NSData *data,NSString *path,NSString *reason) {
    Check([data writeToFile:path atomically:YES],@"Write malformed fixture");
    uint32_t type=99,crypt=99;NSError *error=nil;
    Check(!HDInspectMachO(path,&type,&crypt,&error),reason);
    Check(type==0 && crypt==0 && error.code==65,@"Malformed metadata fails closed");
}
static NSString *Directory(NSString *root,NSString *leaf){
    NSString *path=[root stringByAppendingPathComponent:leaf];
    Check([NSFileManager.defaultManager createDirectoryAtPath:path withIntermediateDirectories:YES attributes:nil error:nil],@"Create application image fixture");return path;
}
static void CheckAppImages(NSString *root){
    NSFileManager *fm=NSFileManager.defaultManager;
    HDumpApp *app=[HDumpApp new];app.path=[NSURL fileURLWithPath:Directory(root,@"Fixture.app")].URLByResolvingSymlinksInPath.path;app.executable=[app.path stringByAppendingPathComponent:@"Fixture"];
    Check([Thin(CPU_SUBTYPE_ARM64_ALL,0) writeToFile:app.executable atomically:YES],@"Write app main fixture");
    NSError *error=nil;NSArray<HDumpImage *> *images=HDImagesForApp(app,&error);
    Check(images.count==1 && error==nil && [images[0].hostExecutable isEqualToString:app.executable],@"Absent optional directories retain main executable");
    NSString *frameworks=Directory(app.path,@"Frameworks");
    NSString *framework=Directory(frameworks,@"Library.framework");
    Check([Thin(CPU_SUBTYPE_ARM64_ALL,0) writeToFile:[framework stringByAppendingPathComponent:@"Library"] atomically:YES],@"Write framework fixture");
    NSString *extension=Directory(app.path,@"PlugIns/Widget.appex");
    NSString *extensionMain=[extension stringByAppendingPathComponent:@"Widget"];
    Check([@{@"CFBundleExecutable":@"Widget"} writeToFile:[extension stringByAppendingPathComponent:@"Info.plist"] atomically:YES],@"Write extension info fixture");
    Check([Thin(CPU_SUBTYPE_ARM64_ALL,0) writeToFile:extensionMain atomically:YES],@"Write extension main fixture");
    NSString *extensionFrameworks=Directory(extension,@"Frameworks");
    NSString *extensionLibrary=[extensionFrameworks stringByAppendingPathComponent:@"Support.dylib"];
    Check([Thin(CPU_SUBTYPE_ARM64_ALL,0) writeToFile:extensionLibrary atomically:YES],@"Write extension library fixture");
    NSString *extensionRootLibrary=[extension stringByAppendingPathComponent:@"RootSupport.dylib"];
    Check([Thin(CPU_SUBTYPE_ARM64_ALL,0) writeToFile:extensionRootLibrary atomically:YES],@"Write extension-root library fixture");
    NSString *nestedExtension=Directory(extension,@"PlugIns/Nested.appex");
    NSString *nestedMain=[nestedExtension stringByAppendingPathComponent:@"Nested"];
    Check([@{@"CFBundleExecutable":@"Nested"} writeToFile:[nestedExtension stringByAppendingPathComponent:@"Info.plist"] atomically:YES],@"Write nested extension info fixture");
    Check([Thin(CPU_SUBTYPE_ARM64_ALL,0) writeToFile:nestedMain atomically:YES] && [Thin(CPU_SUBTYPE_ARM64_ALL,0) writeToFile:[nestedExtension stringByAppendingPathComponent:@"NestedSupport.dylib"] atomically:YES],@"Write nested extension images");
    NSString *linkedLibrary=[extension stringByAppendingPathComponent:@"Linked.dylib"];
    NSString *outsideLibrary=[root stringByAppendingPathComponent:@"Outside.dylib"];
    Check([Thin(CPU_SUBTYPE_ARM64_ALL,0) writeToFile:outsideLibrary atomically:YES] && symlink(outsideLibrary.fileSystemRepresentation,linkedLibrary.fileSystemRepresentation)==0,@"Write library link outside the application bundle");
    Check([Thin(CPU_SUBTYPE_ARM64_ALL,0) writeToFile:[app.path stringByAppendingPathComponent:@"Top.dylib"] atomically:YES],@"Write top-level library fixture");
    error=nil;images=HDImagesForApp(app,&error);
    Check(images.count==8 && error==nil,@"Complete app/framework/extension/dylib inventory without linked libraries");
    BOOL foundRootLibrary=NO;
    for(HDumpImage *image in images){
        BOOL extensionImage=[image.path hasPrefix:[extension stringByAppendingString:@"/"]];
        BOOL nestedImage=[image.path hasPrefix:[nestedExtension stringByAppendingString:@"/"]];
        Check([image.hostExecutable isEqualToString:(nestedImage?nestedMain:(extensionImage?extensionMain:app.executable))],@"Each image keeps the nearest application or extension host");
        if([image.path isEqualToString:extensionRootLibrary])foundRootLibrary=[image.kind isEqualToString:@"dylib"];
    }
    Check(foundRootLibrary,@"Extension-root dylib is included under the extension host");
    Check([fm removeItemAtPath:frameworks error:nil],@"Remove framework fixture");
    Check([@"not a directory" writeToFile:frameworks atomically:YES encoding:NSUTF8StringEncoding error:nil],@"Replace optional framework directory with a file");
    error=nil;Check(HDImagesForApp(app,&error)==nil && error.code==74,@"Directory failures cannot return a successful partial list");
    Check([fm removeItemAtPath:frameworks error:nil],@"Remove non-directory fixture");
    NSString *nested=Directory(app.path,@"Frameworks");
    for(int i=0;i<11;i++)nested=Directory(nested,@"Nested");
    error=nil;Check(HDImagesForApp(app,&error)==nil && error.code==65,@"Depth limit reports an incomplete inventory instead of truncating");
    Check([fm removeItemAtPath:frameworks error:nil],@"Remove nested fixture");
    Check([fm removeItemAtPath:[app.path stringByAppendingPathComponent:@"PlugIns"] error:nil] && [fm removeItemAtPath:[app.path stringByAppendingPathComponent:@"Top.dylib"] error:nil],@"Remove other images before checking the precise inventory limit");
    frameworks=Directory(app.path,@"Frameworks");
    NSData *binary=Thin(CPU_SUBTYPE_ARM64_ALL,0);
    for(unsigned i=0;i<4095;i++){
        NSString *leaf=[NSString stringWithFormat:@"Library-%04u.dylib",i];
        Check([binary writeToFile:[frameworks stringByAppendingPathComponent:leaf] atomically:NO],@"Write inventory limit fixture");
    }
    error=nil;images=HDImagesForApp(app,&error);
    Check(images.count==4096 && error==nil,@"Exactly 4096 images are accepted");
    Check([binary writeToFile:[frameworks stringByAppendingPathComponent:@"Overflow.dylib"] atomically:NO],@"Write one additional image");
    error=nil;Check(HDImagesForApp(app,&error)==nil && error.code==65 && [error.localizedDescription containsString:@"4096"],@"Image limit reports an error before publishing a truncated plan");
    Check([fm removeItemAtPath:frameworks error:nil] && [fm removeItemAtPath:app.executable error:nil],@"Remove limit and main fixtures");
    error=nil;Check(HDImagesForApp(app,&error)==nil && error.code==65,@"Missing main cannot turn frameworks into the main image");
}
int main(void) {
    @autoreleasepool {
        NSString *root=[NSTemporaryDirectory() stringByAppendingPathComponent:[@"headerdump-inspect-" stringByAppendingString:NSUUID.UUID.UUIDString]];
        Check([NSFileManager.defaultManager createDirectoryAtPath:root withIntermediateDirectories:NO attributes:nil error:nil],@"Create fixtures");
        NSString *path=[root stringByAppendingPathComponent:@"macho"];
        @try {
            uint32_t type=0,crypt=0;
            Check([Thin(CPU_SUBTYPE_ARM64_ALL,0) writeToFile:path atomically:YES],@"Write thin fixture");
            Check(HDInspectMachO(path,&type,&crypt,NULL) && type==MH_EXECUTE && crypt==0,@"Thin clear image");
            Check([HDMachOArchitecture(path,NULL) isEqualToString:@"arm64"],@"Thin architecture");
            Check([Thin(CPU_SUBTYPE_ARM64_V8,0) writeToFile:path atomically:YES],@"Write v8 fixture");
            Check([HDMachOArchitecture(path,NULL) isEqualToString:@"v8"],@"Use pinned ipsw's exact v8 subtype spelling");
            Check([Thin(CPU_SUBTYPE_ARM64E,1) writeToFile:path atomically:YES],@"Write encrypted fixture");
            Check(HDMachOIsEncrypted(path,&crypt) && crypt==1,@"Thin encrypted image");
            arm64eDevice=NO;Check(!HDInspectMachO(path,NULL,NULL,NULL),@"Reject incompatible thin arm64e");arm64eDevice=YES;
            Check([Fat() writeToFile:path atomically:YES],@"Write fat fixture");
            Check(HDMachOIsEncrypted(path,&crypt) && crypt==1 && [HDMachOArchitecture(path,NULL) isEqualToString:@"arm64e"],@"Fat selects arm64e slice");
            arm64eDevice=NO;Check(!HDMachOIsEncrypted(path,&crypt) && crypt==0 && [HDMachOArchitecture(path,NULL) isEqualToString:@"arm64"],@"Fat selects arm64 fallback");arm64eDevice=YES;

            NSMutableData *bad=Fat();struct fat_arch *entries=(struct fat_arch *)((char *)bad.mutableBytes+sizeof(struct fat_header));
            entries[1].size=OSSwapHostToBigInt32(8);Reject(bad,path,@"Reject slice smaller than its header");
            bad=Fat();entries=(struct fat_arch *)((char *)bad.mutableBytes+sizeof(struct fat_header));
            entries[1].offset=OSSwapHostToBigInt32(8);Reject(bad,path,@"Reject slice overlapping fat table");
            bad=Fat();struct mach_header_64 *header=(struct mach_header_64 *)((char *)bad.mutableBytes+0x2000);
            header->cpusubtype=CPU_SUBTYPE_ARM64_ALL;Reject(bad,path,@"Reject fat/header subtype mismatch");
            bad=Thin(CPU_SUBTYPE_ARM64_ALL,1);struct encryption_info_command_64 *encryption=(struct encryption_info_command_64 *)((char *)bad.mutableBytes+sizeof(struct mach_header_64));
            encryption->cryptoff=0x1ff;Reject(bad,path,@"Reject encryption outside slice");
            bad=Thin(CPU_SUBTYPE_ARM64_ALL,1);encryption=(struct encryption_info_command_64 *)((char *)bad.mutableBytes+sizeof(struct mach_header_64));
            encryption->cryptoff=8;Reject(bad,path,@"Reject encryption overlapping commands");
            bad=Thin(CPU_SUBTYPE_ARM64_ALL,0);header=(struct mach_header_64 *)bad.mutableBytes;header->ncmds=2;
            Reject(bad,path,@"Reject inconsistent command count");
            bad=Thin(CPU_SUBTYPE_ARM64_ALL,0);encryption=(struct encryption_info_command_64 *)((char *)bad.mutableBytes+sizeof(struct mach_header_64));
            encryption->cmdsize=7;Reject(bad,path,@"Reject misaligned command size");
            bad=Thin(CPU_SUBTYPE_ARM64_ALL,0);header=(struct mach_header_64 *)bad.mutableBytes;
            header->ncmds=2;header->sizeofcmds=2*sizeof(struct encryption_info_command_64);
            memcpy((char *)bad.mutableBytes+sizeof(*header)+sizeof(struct encryption_info_command_64),(char *)bad.bytes+sizeof(*header),sizeof(struct encryption_info_command_64));
            Reject(bad,path,@"Reject duplicate encryption commands");
            Reject([NSMutableData dataWithLength:4],path,@"Reject truncated header");
            Check(!HDInspectMachO(root,NULL,NULL,NULL),@"Reject directory input");
            NSString *fifo=[root stringByAppendingPathComponent:@"fifo"];
            Check(mkfifo(fifo.fileSystemRepresentation,0600)==0 && !HDInspectMachO(fifo,NULL,NULL,NULL),@"Reject FIFO without blocking");
            CheckAppImages(root);
        } @finally {[NSFileManager.defaultManager removeItemAtPath:root error:nil];}
        fprintf(stderr,"Mach-O inspector: %s (%lu failures)\n",failures?"FAILED":"passed",(unsigned long)failures);
        return failures?1:0;
    }
}
