#import <Foundation/Foundation.h>
#import "HDumpModel.h"
#import "HDumpFiles.h"
#import "HDumpProcess.h"
#include <libkern/OSByteOrder.h>
#include <mach-o/fat.h>
#include <mach-o/loader.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <signal.h>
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
static NSString *applicationRoot;
static NSDictionary<NSString *,NSString *> *systemRoots;
static NSDictionary<NSString *,NSString *> *cachePaths;
// Only the existing signal-state boundary is substituted. A selected real
// filesystem-view lookup observes cancellation while a traversal is active.
static int discoverySignal,cancelWithSignal;
static NSString *cancelAtPath,*unvisitedPath;
static NSUInteger cancellationTriggers,unvisitedReads,discoveryPathReads;
BOOL HDInterrupted(void){return discoverySignal!=0;}
int HDInterruptionStatus(void){return discoverySignal?128+discoverySignal:143;}
// The parent observes a real directory; only the recursive read sees the
// missing/replaced path. No runtime API or stat implementation is substituted.
static NSString *changingSubtree,*changedView;
NSString *HDHostPath(NSString *path) {
    discoveryPathReads++;
    if([path isEqualToString:unvisitedPath])unvisitedReads++;
    if(cancelAtPath && [path isEqualToString:cancelAtPath]){
        discoverySignal=cancelWithSignal;cancelAtPath=nil;cancellationTriggers++;
    }
    if(cachePaths[path])return cachePaths[path];
    if(changingSubtree && [path isEqualToString:changingSubtree])return changedView;
    if(applicationRoot && [@[@"/Applications",@"/private/var/containers/Bundle/Application",@"/var/containers/Bundle/Application"] containsObject:path])
        return [applicationRoot stringByAppendingString:@"-missing"];
    for(NSString *root in systemRoots)
        if([path isEqualToString:root] || [path hasPrefix:[root stringByAppendingString:@"/"]])return [systemRoots[root] stringByAppendingString:[path substringFromIndex:root.length]];
    return path;
}
NSString *HDRealPath(NSString *path) {return path;}
NSString *HDJBPath(const char *path) {return strcmp(path,"/Applications")==0?applicationRoot:nil;}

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
static void CheckSharedCachePaths(NSString *root){
    NSFileManager *fm=NSFileManager.defaultManager;
    NSArray<NSString *> *candidates=@[@"/System/Library/Caches/com.apple.dyld/dyld_shared_cache_arm64e",
                                     @"/private/preboot/Cryptexes/OS/System/Library/dyld/dyld_shared_cache_arm64e",
                                     @"/private/preboot/Cryptexes/OS/System/Library/Caches/com.apple.dyld/dyld_shared_cache_arm64e",
                                     @"/System/Cryptexes/OS/System/Library/dyld/dyld_shared_cache_arm64e",
                                     @"/System/Library/dyld/dyld_shared_cache_arm64e"];
    char resolved[PATH_MAX];
    if(!realpath(Directory(root,@"SharedCaches").fileSystemRepresentation,resolved)){Check(NO,@"Resolve cache fixture root");return;}
    NSString *directory=@(resolved);
    NSMutableDictionary<NSString *,NSString *> *mapped=[NSMutableDictionary dictionary];
    for(NSUInteger i=0;i<candidates.count;i++)mapped[candidates[i]]=[directory stringByAppendingPathComponent:[NSString stringWithFormat:@"candidate-%lu",(unsigned long)i]];
    cachePaths=mapped;
    @try{
        Check(HDSharedCachePath()==nil,@"Missing mapped cache candidates cannot use the host's real caches");
        // These files test path selection only; ipsw still validates cache format.
        for(NSString *candidate in candidates){
            NSString *path=mapped[candidate];
            Check([@"cache path fixture" writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil],@"Write an isolated cache candidate");
            Check([HDSharedCachePath() isEqualToString:path],@"Each supported system or Cryptex candidate can be selected independently");
            Check([fm removeItemAtPath:path error:nil],@"Remove isolated cache candidate");
        }
        NSString *first=mapped[candidates[0]],*second=mapped[candidates[1]],*third=mapped[candidates[2]],*fourth=mapped[candidates[3]],*last=mapped[candidates[4]];
        Directory(directory,first.lastPathComponent);
        Check(mkfifo(second.fileSystemRepresentation,0600)==0,@"Create an earlier cache FIFO with no writer");
        Check(symlink("missing-cache",third.fileSystemRepresentation)==0,@"Create an earlier dangling cache link");
        Check(symlink(first.fileSystemRepresentation,fourth.fileSystemRepresentation)==0,@"Create an earlier cache link to a directory");
        Check([@"later cache fixture" writeToFile:last atomically:YES encoding:NSUTF8StringEncoding error:nil],@"Write the later readable regular cache candidate");
        Check([HDSharedCachePath() isEqualToString:last],@"Directories, FIFO and dangling/directory links cannot hide a later regular cache or block selection");
        Check([fm removeItemAtPath:first error:nil] && [@"first cache fixture" writeToFile:first atomically:YES encoding:NSUTF8StringEncoding error:nil],@"Replace the first directory with a regular cache candidate");
        Check([HDSharedCachePath() isEqualToString:first],@"The first readable regular cache keeps precedence over a later one");
        Check([fm removeItemAtPath:first error:nil],@"Remove the first regular cache candidate");
        NSString *target=[directory stringByAppendingPathComponent:@"compatibility-cache"];
        Check([@"linked cache fixture" writeToFile:target atomically:YES encoding:NSUTF8StringEncoding error:nil] && symlink(target.fileSystemRepresentation,first.fileSystemRepresentation)==0,@"Create a compatibility link to a readable regular cache");
        Check([HDSharedCachePath() isEqualToString:target],@"A valid compatibility link keeps candidate precedence and returns its canonical file path");
        Check([fm removeItemAtPath:target error:nil],@"Remove the compatibility link target");
        Check([HDSharedCachePath() isEqualToString:last],@"A newly dangling first link falls through to the later readable cache");
        Check([fm removeItemAtPath:last error:nil],@"Remove the final readable cache candidate");
        Check(HDSharedCachePath()==nil,@"Only directories, FIFO and dangling links cannot authorize a cache path");
    }@finally{cachePaths=nil;}
}
static void CheckSystemDiscovery(NSString *root){
    NSFileManager *fm=NSFileManager.defaultManager;
    NSString *frameworks=Directory(root,@"SystemFrameworks");
    systemRoots=@{@"/System/Library/Frameworks":frameworks,@"/System/Library/PrivateFrameworks":[root stringByAppendingPathComponent:@"MissingPrivate"],@"/usr/lib":[root stringByAppendingPathComponent:@"MissingLibraries"]};
    NSString *framework=Directory(frameworks,@"HeaderDumpDiskFixture.framework");
    Check([@{@"CFBundleExecutable":@"DiskFixtureBinary"} writeToFile:[framework stringByAppendingPathComponent:@"Info.plist"] atomically:YES],@"Write system framework metadata without an on-disk binary");
    Check(HDExecutableForBundle(framework)==nil && [HDImageNameFromFrameworkPath(framework) isEqualToString:@"DiskFixtureBinary"],@"A cache-only framework still resolves its declared executable name when the bundle name differs");
    Check([Thin(CPU_SUBTYPE_ARM64_ALL,0) writeToFile:[frameworks stringByAppendingPathComponent:@"HeaderDumpDiskFixture.dylib"] atomically:YES],@"Write disk system library fixture");
    NSString *linked=[frameworks stringByAppendingPathComponent:@"Linked.framework"];
    Check(symlink(framework.fileSystemRepresentation,linked.fileSystemRepresentation)==0,@"Create linked system child");
    NSError *error=nil;NSArray<HDumpImage *> *images=HDSystemImages(&error);BOOL foundFramework=NO,foundLibrary=NO,foundLink=NO;
    for(HDumpImage *image in images){
        if([image.path isEqualToString:@"/System/Library/Frameworks/HeaderDumpDiskFixture.framework/DiskFixtureBinary"])foundFramework=[image.kind isEqualToString:@"framework"];
        if([image.path isEqualToString:@"/System/Library/Frameworks/HeaderDumpDiskFixture.dylib"])foundLibrary=YES;
        if([image.path containsString:@"/Linked.framework/"])foundLink=YES;
    }
    Check(images!=nil && error==nil && foundFramework && foundLibrary && !foundLink,@"System discovery keeps framework install names and disk dylibs, tolerates missing optional roots and ignores child links");
    Directory(frameworks,@"Changing");
    NSString *replacement=[root stringByAppendingPathComponent:@"SystemReplacement"];
    Check([@"replaced directory" writeToFile:replacement atomically:YES encoding:NSUTF8StringEncoding error:nil],@"Create non-directory system replacement");
    changingSubtree=@"/System/Library/Frameworks/Changing";
    for(NSString *view in @[[root stringByAppendingPathComponent:@"MissingSystemSubtree"],replacement]){
        changedView=view;error=nil;images=HDSystemImages(&error);BOOL keptLibrary=NO;
        for(HDumpImage *image in images)if([image.path isEqualToString:@"/System/Library/Frameworks/HeaderDumpDiskFixture.dylib"])keptLibrary=YES;
        Check(images!=nil && error==nil && keptLibrary,@"A nested system directory disappearing or becoming a file before recursion preserves sibling images");
    }
    changingSubtree=nil;changedView=nil;
    Check([fm removeItemAtPath:frameworks error:nil] && [@"not a directory" writeToFile:frameworks atomically:YES encoding:NSUTF8StringEncoding error:nil],@"Replace system root with a file");
    error=nil;Check(HDSystemImages(&error)==nil && error.code==74,@"An invalid system root cannot return a successful partial inventory");
    error=nil;Check(HDResolveSharedCacheImage(@"HeaderDumpDiskFixture",&error)==nil && error.code==74,@"Short image names preserve discovery errors because uniqueness is unknown");
    NSString *install=@"/System/Library/Frameworks/HeaderDumpDiskFixture.framework/DiskFixtureBinary";
    error=nil;Check([HDResolveSharedCacheImage(install,&error) isEqualToString:install] && error==nil,@"An explicit system install path remains independently resolvable");
    Check([fm removeItemAtPath:frameworks error:nil],@"Remove invalid system root");
    // Real iOS framework trees nest resources and XPC bundles past the depth cap;
    // the inventory stops descending there instead of failing on device.
    NSString *shallowRoot=Directory(root,@"SystemFrameworks");
    Check([Thin(CPU_SUBTYPE_ARM64_ALL,0) writeToFile:[shallowRoot stringByAppendingPathComponent:@"Shallow.dylib"] atomically:YES],@"Write shallow system library beside a deep tree");
    NSString *deep=shallowRoot;for(int i=0;i<12;i++)deep=Directory(deep,@"Nested");
    Check([Thin(CPU_SUBTYPE_ARM64_ALL,0) writeToFile:[deep stringByAppendingPathComponent:@"TooDeep.dylib"] atomically:YES],@"Write system library past the depth cap");
    error=nil;NSArray<HDumpImage *> *deepImages=HDSystemImages(&error);BOOL foundShallow=NO,foundTooDeep=NO;
    for(HDumpImage *image in deepImages){if([image.path hasSuffix:@"/Shallow.dylib"])foundShallow=YES;if([image.path hasSuffix:@"/TooDeep.dylib"])foundTooDeep=YES;}
    Check(deepImages!=nil && error==nil && foundShallow && !foundTooDeep,@"System depth limit stops descending without failing the inventory");
    systemRoots=nil;
}
static void CheckAppDiscovery(NSString *root){
    NSFileManager *fm=NSFileManager.defaultManager;
    applicationRoot=Directory(root,@"Applications");
    NSString *bundle=Directory(applicationRoot,@"Container/Fixture.app");
    Check([@{@"CFBundleIdentifier":@"com.example.headerdump.discovery",@"CFBundleExecutable":@"Fixture",@"CFBundleDisplayName":@"发现样本",@"CFBundleShortVersionString":@"1.2"} writeToFile:[bundle stringByAppendingPathComponent:@"Info.plist"] atomically:YES],@"Write discovery metadata");
    Check([Thin(CPU_SUBTYPE_ARM64_ALL,1) writeToFile:[bundle stringByAppendingPathComponent:@"Fixture"] atomically:YES],@"Write discovery executable");
    NSError *error=nil;NSArray<HDumpApp *> *apps=HDInstalledApps(&error);BOOL found=NO;
    for(HDumpApp *app in apps)if([app.bundleID isEqualToString:@"com.example.headerdump.discovery"]){found=app.encrypted.boolValue && [app.name isEqualToString:@"发现样本"] && [app.version isEqualToString:@"1.2"];}
    Check(found && error==nil,@"Discover app metadata and encrypted state through the RootHide application root");
    changingSubtree=Directory(applicationRoot,@"Changing");
    NSString *replacement=[root stringByAppendingPathComponent:@"AppReplacement"];
    Check([@"replaced directory" writeToFile:replacement atomically:YES encoding:NSUTF8StringEncoding error:nil],@"Create non-directory application replacement");
    for(NSString *view in @[[root stringByAppendingPathComponent:@"MissingAppSubtree"],replacement]){
        changedView=view;error=nil;apps=HDInstalledApps(&error);BOOL keptApp=NO;
        for(HDumpApp *app in apps)if([app.bundleID isEqualToString:@"com.example.headerdump.discovery"])keptApp=YES;
        Check(apps!=nil && error==nil && keptApp,@"A nested application directory disappearing or becoming a file before recursion preserves other apps");
    }
    changingSubtree=nil;changedView=nil;
    NSString *executable=[bundle stringByAppendingPathComponent:@"Fixture"];
    Check([Thin(CPU_SUBTYPE_ARM64_ALL,0) writeToFile:executable atomically:YES],@"Replace executable with a clear image");
    HDumpApp *resolved=HDResolveApp(@"com.example.headerdump.discovery",&error);
    Check(resolved.encrypted!=nil && !resolved.encrypted.boolValue && error==nil,@"A successfully inspected clear image has a known false state");
    Check([fm removeItemAtPath:executable error:nil],@"Remove executable while preserving application metadata");
    resolved=HDResolveApp(@"com.example.headerdump.discovery",&error);
    Check(resolved!=nil && resolved.encrypted==nil && error==nil,@"A missing executable remains visible with unknown encryption, not false");
    Check([@"invalid Mach-O" writeToFile:executable atomically:YES encoding:NSUTF8StringEncoding error:nil],@"Write an unreadable Mach-O sample");
    resolved=HDResolveApp(@"com.example.headerdump.discovery",&error);
    Check(resolved!=nil && resolved.encrypted==nil && error==nil,@"Invalid Mach-O metadata also yields an unknown encryption state");
    Check([fm removeItemAtPath:applicationRoot error:nil],@"Remove discovery root");
    error=nil;Check(HDInstalledApps(&error)!=nil && error==nil,@"A missing optional application root remains valid");
    Check([@"not a directory" writeToFile:applicationRoot atomically:YES encoding:NSUTF8StringEncoding error:nil],@"Replace application root with a file");
    error=nil;Check(HDInstalledApps(&error)==nil && error.code==74,@"An invalid application root cannot become a successful empty/partial list");
    error=nil;Check(HDResolveApp(@"com.example.headerdump.discovery",&error)==nil && error.code==74,@"App resolution preserves the discovery error instead of reporting no match");
    NSString *explicitBundle=Directory(root,@"Explicit.app");
    Check([@{@"CFBundleExecutable":@"Fixture"} writeToFile:[explicitBundle stringByAppendingPathComponent:@"Info.plist"] atomically:YES],@"Write explicit app metadata");
    error=nil;Check(HDResolveApp(explicitBundle,&error)!=nil && error==nil,@"An explicit app path can still resolve despite a separate discovery failure");
    Check([fm removeItemAtPath:applicationRoot error:nil],@"Remove invalid root");
    NSString *deep=Directory(root,@"Applications");
    for(int i=0;i<6;i++)deep=Directory(deep,@"Nested");
    error=nil;Check(HDInstalledApps(&error)!=nil && error==nil,@"Discovery depth limit stops descending without failing the app list (as v0.1 initial did on device)");
    applicationRoot=nil;
}
static void CheckAppImages(NSString *root){
    NSFileManager *fm=NSFileManager.defaultManager;
    HDumpApp *app=[HDumpApp new];
    // realpath keeps /private/var (macOS temp dirs, iOS /var) like the inspector's canonical image paths;
    // NSURL symlink resolution strips /private and made every host comparison fail.
    char appReal[PATH_MAX];Check(realpath(Directory(root,@"Fixture.app").fileSystemRepresentation,appReal)!=NULL,@"Resolve app fixture path");
    app.path=@(appReal);app.executable=[app.path stringByAppendingPathComponent:@"Fixture"];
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
    error=nil;Check(HDImagesForApp(app,&error)!=nil && error==nil,@"Image depth limit stops descending without failing the image list");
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
static void ArmDiscoveryCancellation(NSString *path,NSString *later,int signal){
    discoverySignal=0;cancelWithSignal=signal;cancelAtPath=path;unvisitedPath=later;
    cancellationTriggers=unvisitedReads=discoveryPathReads=0;
}
static void CheckCancelledDiscovery(id result,NSError *error,int signal,BOOL duringWalk){
    Check(!result && [error.domain isEqualToString:@"HeaderDump"] && error.code==128+signal && [error.localizedDescription containsString:@"discovery interrupted"],@"Cancelled discovery returns no partial inventory or explicit-path fallback and preserves SIGINT/SIGTERM status");
    Check(cancellationTriggers==(duringWalk?1u:0u) && unvisitedReads==0,@"The selected real path observes cancellation exactly once and a later sibling is never inspected");
    if(!duringWalk)Check(discoveryPathReads==0,@"A previously cancelled discovery performs no filesystem-view lookup");
    discoverySignal=0;cancelAtPath=nil;unvisitedPath=nil;
}
static void CheckDiscoveryCancellation(NSString *root){
    char resolved[PATH_MAX];
    if(!realpath(Directory(root,@"DiscoveryCancellation").fileSystemRepresentation,resolved)){Check(NO,@"Resolve cancellation fixture root");return;}
    NSString *directory=@(resolved);
    applicationRoot=Directory(directory,@"Applications");
    NSString *firstApps=Directory(applicationRoot,@"A"),*laterApps=Directory(applicationRoot,@"Z");
    NSString *explicitApp=Directory(firstApps,@"First.app");
    for(NSString *bundle in @[explicitApp,Directory(laterApps,@"Later.app")]){
        Check([@{@"CFBundleIdentifier":[@"com.example.headerdump.cancel." stringByAppendingString:bundle.lastPathComponent],@"CFBundleExecutable":@"Fixture"} writeToFile:[bundle stringByAppendingPathComponent:@"Info.plist"] atomically:YES],@"Write cancellable application metadata");
        Check([Thin(CPU_SUBTYPE_ARM64_ALL,0) writeToFile:[bundle stringByAppendingPathComponent:@"Fixture"] atomically:YES],@"Write cancellable application executable");
    }
    NSString *system=Directory(directory,@"System");
    for(NSString *leaf in @[@"A/First.dylib",@"Z/Later.dylib"]){
        NSString *path=[system stringByAppendingPathComponent:leaf];Directory(system,leaf.stringByDeletingLastPathComponent);
        Check([Thin(CPU_SUBTYPE_ARM64_ALL,0) writeToFile:path atomically:YES],@"Write cancellable system image");
    }
    systemRoots=@{@"/System/Library/Frameworks":system,@"/System/Library/PrivateFrameworks":[directory stringByAppendingPathComponent:@"MissingPrivate"],@"/usr/lib":[directory stringByAppendingPathComponent:@"MissingLibraries"]};
    HDumpApp *app=[HDumpApp new];app.path=Directory(directory,@"Images.app");app.executable=[app.path stringByAppendingPathComponent:@"Fixture"];
    Check([Thin(CPU_SUBTYPE_ARM64_ALL,0) writeToFile:app.executable atomically:YES],@"Write cancellable image-plan main executable");
    NSString *firstImage=[Directory(app.path,@"Frameworks/A") stringByAppendingPathComponent:@"First.dylib"];
    NSString *laterImage=[Directory(app.path,@"Frameworks/Z") stringByAppendingPathComponent:@"Later.dylib"];
    for(NSString *path in @[firstImage,laterImage])Check([Thin(CPU_SUBTYPE_ARM64_ALL,0) writeToFile:path atomically:YES],@"Write cancellable application image");
    @try{
        for(NSNumber *number in @[@(SIGINT),@(SIGTERM)])for(unsigned scenario=0;scenario<5;scenario++){
            int signal=number.intValue;NSError *error=nil;id result=nil;
            NSString *trigger=scenario<2?firstApps:(scenario==2?firstImage:@"/System/Library/Frameworks/A");
            NSString *later=scenario<2?laterApps:(scenario==2?laterImage:@"/System/Library/Frameworks/Z");
            ArmDiscoveryCancellation(trigger,later,signal);
            if(scenario==0)result=HDInstalledApps(&error);
            else if(scenario==1)result=HDResolveApp(explicitApp,&error);
            else if(scenario==2)result=HDImagesForApp(app,&error);
            else if(scenario==3)result=HDSystemImages(&error);
            else result=HDResolveSharedCacheImage(@"/System/Library/Frameworks/A/First.dylib",&error);
            CheckCancelledDiscovery(result,error,signal,YES);

            ArmDiscoveryCancellation(nil,nil,signal);discoverySignal=signal;error=nil;result=nil;
            if(scenario==0)result=HDInstalledApps(&error);
            else if(scenario==1)result=HDResolveApp(explicitApp,&error);
            else if(scenario==2)result=HDImagesForApp(app,&error);
            else if(scenario==3)result=HDSystemImages(&error);
            else result=HDResolveSharedCacheImage(@"/System/Library/Frameworks/A/First.dylib",&error);
            CheckCancelledDiscovery(result,error,signal,NO);
        }
        NSError *error=nil;
        Check(HDInstalledApps(&error).count==2 && error==nil,@"Application inventory remains available after fixture cancellation resets");
        Check(HDImagesForApp(app,&error).count==3 && error==nil,@"Application image inventory remains complete without cancellation");
        Check(HDSystemImages(&error)!=nil && error==nil,@"System inventory remains available without caching a cancellation failure");
    }@finally{discoverySignal=0;cancelAtPath=nil;unvisitedPath=nil;applicationRoot=nil;systemRoots=nil;}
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
            CheckAppDiscovery(root);
            CheckSystemDiscovery(root);
            CheckSharedCachePaths(root);
            CheckDiscoveryCancellation(root);
        } @finally {[NSFileManager.defaultManager removeItemAtPath:root error:nil];}
        fprintf(stderr,"Mach-O inspector: %s (%lu failures)\n",failures?"FAILED":"passed",(unsigned long)failures);
        return failures?1:0;
    }
}
