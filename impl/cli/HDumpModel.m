#include <stdint.h>
#include <stdlib.h>
#include <errno.h>
#include <string.h>
#import "HDumpModel.h"
#import "HDumpFiles.h"
#import "HDumpDecrypt.h"
#import "HDumpProcess.h"
#import <mach-o/fat.h>
#import <libkern/OSByteOrder.h>
#import <fcntl.h>
#import <mach-o/loader.h>
#import <mach-o/dyld.h>
#import <sys/stat.h>
#import <dirent.h>
#import <limits.h>
#import <unistd.h>
#include <dlfcn.h>
#include <stdbool.h>
#include <uuid/uuid.h>
#import <dispatch/dispatch.h>

@implementation HDumpImage @end
@implementation HDumpApp @end

static NSString *HDReadString(id value, NSString *fallback) {
    if ([value isKindOfClass:NSString.class] && [value length]) return value;
    return fallback;
}

static NSString *HDExecutableName(id value) {
    NSString *name=HDReadString(value,nil);
    return name.length && ![name containsString:@"/"] && ![name isEqualToString:@"."] && ![name isEqualToString:@".."] && [name rangeOfCharacterFromSet:[NSCharacterSet controlCharacterSet]].location==NSNotFound?name:nil;
}
static NSString *HDHostPathForRead(NSString *path) { return HDHostPath(path); }
static BOOL HDDiscoveryContinues(NSError **error) {
    if(!HDInterrupted())return YES;
    if(error)*error=HDError(HDInterruptionStatus(),@"Image discovery interrupted.");return NO;
}
static NSString *HDCanonicalExistingPath(NSString *path) {
    char buffer[PATH_MAX];
    if(realpath(HDHostPath(path).fileSystemRepresentation,buffer))return HDRealPath(@(buffer));
    return path.stringByStandardizingPath;
}

// Bound every read to its slice, including load commands in fat files. Fail closed.
static BOOL HDInspectMachOSlice(NSString *path,uint32_t *fileType,uint32_t *cryptID,NSString **architecture,NSError **error) {
    if(fileType)*fileType=0;if(cryptID)*cryptID=0;
    int fd=open(HDHostPath(path).fileSystemRepresentation,O_RDONLY|O_CLOEXEC|O_NONBLOCK);
    struct stat st;BOOL ok=NO;uint64_t base=0,size=0;uint32_t magic=0,selectedSubtype=0;BOOL fat=NO;
    if(fd<0 || fstat(fd,&st)!=0 || !S_ISREG(st.st_mode) || st.st_size<(off_t)sizeof(struct mach_header_64))goto finish;
    size=(uint64_t)st.st_size;
    if(pread(fd,&magic,4,0)!=4)goto finish;
    if(magic==FAT_MAGIC || magic==FAT_CIGAM || magic==FAT_MAGIC_64 || magic==FAT_CIGAM_64) {
        fat=YES;
        BOOL swap=magic==FAT_CIGAM || magic==FAT_CIGAM_64;
        BOOL wide=magic==FAT_MAGIC_64 || magic==FAT_CIGAM_64;
        uint32_t count=0;if(pread(fd,&count,4,4)!=4)goto finish;
        if(swap)count=OSSwapInt32(count);
        if(count==0 || count>64)goto finish;
        uint64_t table=sizeof(struct fat_header)+(uint64_t)count*(wide?sizeof(struct fat_arch_64):sizeof(struct fat_arch));
        if(table>(uint64_t)st.st_size)goto finish;
        BOOL found=NO;int best=-1;
        for(uint32_t i=0;i<count;i++) {
            struct fat_arch_64 a={0};struct fat_arch b={0};
            uint64_t off=8+(uint64_t)i*(wide?sizeof(a):sizeof(b));
            cpu_type_t cpu;cpu_subtype_t sub;uint64_t slice,n;
            if(wide) {
                if(off+sizeof(a)>(uint64_t)st.st_size || pread(fd,&a,sizeof(a),(off_t)off)!=sizeof(a))goto finish;
                cpu=swap?OSSwapInt32(a.cputype):a.cputype;sub=swap?OSSwapInt32(a.cpusubtype):a.cpusubtype;
                slice=swap?OSSwapInt64(a.offset):a.offset;n=swap?OSSwapInt64(a.size):a.size;
            } else {
                if(off+sizeof(b)>(uint64_t)st.st_size || pread(fd,&b,sizeof(b),(off_t)off)!=sizeof(b))goto finish;
                cpu=swap?OSSwapInt32(b.cputype):b.cputype;sub=swap?OSSwapInt32(b.cpusubtype):b.cpusubtype;
                slice=swap?OSSwapInt32(b.offset):b.offset;n=swap?OSSwapInt32(b.size):b.size;
            }
            if(slice<table || slice>(uint64_t)st.st_size || !n || n>(uint64_t)st.st_size-slice)goto finish;
            int rank=HDArm64SliceRank((uint32_t)sub);
            if(cpu==CPU_TYPE_ARM64 && rank>0 && rank>best) {
                if(n<sizeof(struct mach_header_64))goto finish;
                base=slice;size=n;selectedSubtype=(uint32_t)sub;best=rank;found=YES;
            }
        }
        if(!found || pread(fd,&magic,4,(off_t)base)!=4)goto finish;
    }
    {
        BOOL wide=magic==MH_MAGIC_64 || magic==MH_CIGAM_64;
        BOOL swap=magic==MH_CIGAM || magic==MH_CIGAM_64;
        if(!wide && magic!=MH_MAGIC && magic!=MH_CIGAM)goto finish;
        struct mach_header_64 h;
        if(!wide || size<sizeof(h))goto finish;
        if(pread(fd,&h,sizeof(h),(off_t)base)!=sizeof(h))goto finish;
        uint32_t subtype=swap?OSSwapInt32(h.cpusubtype):(uint32_t)h.cpusubtype;
        if((swap?OSSwapInt32(h.cputype):(uint32_t)h.cputype)!=CPU_TYPE_ARM64 || !HDArm64SliceRank(subtype) || (fat && subtype!=selectedSubtype))goto finish;
        uint32_t count=swap?OSSwapInt32(h.ncmds):h.ncmds;
        uint32_t bytes=swap?OSSwapInt32(h.sizeofcmds):h.sizeofcmds;
        uint64_t cursor=wide?32:28;
        if(cursor>size || bytes>size-cursor || count>65536 || count>bytes/8)goto finish;
        uint64_t limit=cursor+bytes;uint32_t encrypted=0;BOOL foundEncryption=NO;
        for(uint32_t i=0;i<count;i++) {
            struct load_command lc;
            if(cursor+sizeof(lc)>limit || pread(fd,&lc,sizeof(lc),(off_t)(base+cursor))!=sizeof(lc))goto finish;
            uint32_t cmd=swap?OSSwapInt32(lc.cmd):lc.cmd,len=swap?OSSwapInt32(lc.cmdsize):lc.cmdsize;
            if(len<8 || len>limit-cursor || len%(wide?8u:4u))goto finish;
            if(cmd==LC_ENCRYPTION_INFO || cmd==LC_ENCRYPTION_INFO_64) {
                if(foundEncryption || cmd!=LC_ENCRYPTION_INFO_64)goto finish;foundEncryption=YES;
                struct encryption_info_command ec;
                if(len<(cmd==LC_ENCRYPTION_INFO_64?24u:20u) || pread(fd,&ec,sizeof(ec),(off_t)(base+cursor))!=sizeof(ec))goto finish;
                uint64_t cryptoff=swap?OSSwapInt32(ec.cryptoff):ec.cryptoff;
                uint64_t cryptsize=swap?OSSwapInt32(ec.cryptsize):ec.cryptsize;
                encrypted=swap?OSSwapInt32(ec.cryptid):ec.cryptid;
                if(cryptoff>size || cryptsize>size-cryptoff || (encrypted && (!cryptsize || cryptoff<limit)))goto finish;
            }
            cursor+=len;
        }
        if(cursor!=limit)goto finish;
        if(architecture){
            uint32_t value=subtype & ~CPU_SUBTYPE_MASK;
            *architecture=value==CPU_SUBTYPE_ARM64E?@"arm64e":(value==CPU_SUBTYPE_ARM64_V8?@"v8":@"arm64");
        }
        if(fileType)*fileType=swap?OSSwapInt32(h.filetype):h.filetype;
        if(cryptID)*cryptID=encrypted;ok=YES;
    }
finish:
    if(fd>=0)close(fd);
    if(!ok && error)*error=HDError(65,[NSString stringWithFormat:@"Cannot read a valid arm64 Mach-O: %@",path]);
    return ok;
}
BOOL HDInspectMachO(NSString *path,uint32_t *fileType,uint32_t *cryptID,NSError **error) {
    return HDInspectMachOSlice(path,fileType,cryptID,NULL,error);
}
NSString *HDMachOArchitecture(NSString *path,NSError **error) {
    NSString *architecture=nil;return HDInspectMachOSlice(path,NULL,NULL,&architecture,error)?architecture:nil;
}
BOOL HDMachOIsEncrypted(NSString *path,uint32_t *cryptID) {
    uint32_t value=0;BOOL ok=HDInspectMachO(path,NULL,&value,NULL);if(cryptID)*cryptID=value;return ok && value!=0;
}
BOOL HDIsMachO(NSString *path) { return HDInspectMachO(path,NULL,NULL,NULL); }

static NSArray<NSString *> *HDAppRoots(void) {
    NSMutableOrderedSet *roots=[NSMutableOrderedSet orderedSetWithArray:@[@"/Applications", @"/private/var/containers/Bundle/Application", @"/var/containers/Bundle/Application"]];
    NSString *jailbreakApps=HDJBPath("/Applications");
    if(jailbreakApps)[roots addObject:jailbreakApps];
    return roots.array;
}

static BOOL HDWalkApps(NSString *directory, NSMutableArray<HDumpApp *> *result, NSUInteger depth, BOOL optional, NSError **error) {
    if(!HDDiscoveryContinues(error))return NO;
    NSString *view = HDHostPathForRead(directory);
    NSFileManager *fm = NSFileManager.defaultManager;
    // RootHide may expose an application root through a compatibility link;
    // roots can be resolved, while child links are still excluded below.
    struct stat root;
    if(stat(view.fileSystemRepresentation,&root)!=0){
        if(depth>0 || (optional && errno==ENOENT))return YES;
        if(error)*error=HDError(74,[NSString stringWithFormat:@"Cannot inspect application directory %@: %s",directory,strerror(errno)]);return NO;
    }
    if(!S_ISDIR(root.st_mode)){if(depth>0)return YES;if(error)*error=HDError(74,[@"Application root is not a directory: " stringByAppendingString:directory]);return NO;}
    // Device containers hold deep, protected and churning subtrees. Like the first
    // build that worked on device, skip what cannot be read below a root instead
    // of hiding every installed app; a broken root itself is still an error.
    if(depth>5)return YES;
    NSError *readError=nil;
    NSArray<NSString *> *entries = [[fm contentsOfDirectoryAtPath:view error:&readError] sortedArrayUsingSelector:@selector(compare:)];
    if(!HDDiscoveryContinues(error))return NO;
    if(!entries && depth>0)return YES;
    if(!entries){if(error)*error=HDError(74,[NSString stringWithFormat:@"Cannot enumerate application directory %@: %@",directory,readError.localizedDescription?:@"Read failed"]);return NO;}
    for (NSString *entry in entries) {
        if(!HDDiscoveryContinues(error))return NO;
        if ([entry hasPrefix:@"."]) continue;
        NSString *candidate = [view stringByAppendingPathComponent:entry];
        struct stat st;
        if(lstat(candidate.fileSystemRepresentation,&st)!=0)continue;
        if(!S_ISDIR(st.st_mode))continue;
        NSString *infoPath = [candidate stringByAppendingPathComponent:@"Info.plist"];
        NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:infoPath];
        if ([entry.pathExtension.lowercaseString isEqualToString:@"app"] && [info isKindOfClass:NSDictionary.class]) {
            NSString *bundleID = HDReadString(info[@"CFBundleIdentifier"], nil);
            NSString *exeName = HDExecutableName(info[@"CFBundleExecutable"]);
            if (bundleID && exeName) {
                if(result.count>=10000){if(error)*error=HDError(65,@"Application discovery exceeds 10000 entries; refusing an incomplete app list.");return NO;}
                HDumpApp *app = [HDumpApp new];
                app.bundleID = bundleID;
                app.name = HDReadString(info[@"CFBundleDisplayName"], HDReadString(info[@"CFBundleName"], bundleID));
                app.version = HDReadString(info[@"CFBundleShortVersionString"], HDReadString(info[@"CFBundleVersion"], @"?"));
                app.path = HDCanonicalExistingPath(candidate);
                app.executable = HDCanonicalExistingPath([candidate stringByAppendingPathComponent:exeName]);
                uint32_t crypt=0;
                app.encrypted = HDInspectMachO(app.executable,NULL,&crypt,NULL)?(crypt!=0?@YES:@NO):nil;
                [result addObject:app];
            }
            continue;
        }
        if (![entry.pathExtension.lowercaseString isEqualToString:@"framework"] && ![entry.pathExtension.lowercaseString isEqualToString:@"appex"]) {
            if(!HDWalkApps(candidate,result,depth+1,NO,error))return NO;
        }
    }
    return YES;
}

NSArray<HDumpApp *> *HDInstalledApps(NSError **error) {
    if(!HDDiscoveryContinues(error))return nil;
    NSMutableArray<HDumpApp *> *apps = [NSMutableArray array];
    for (NSString *root in HDAppRoots())if(!HDWalkApps(root,apps,0,YES,error))return nil;
    NSMutableDictionary<NSString *, HDumpApp *> *unique = [NSMutableDictionary dictionary];
    for (HDumpApp *app in apps) {
        if(!HDDiscoveryContinues(error))return nil;
        if(!unique[app.bundleID])unique[app.bundleID]=app;
    }
    NSArray *sorted = [unique.allValues sortedArrayUsingComparator:^NSComparisonResult(HDumpApp *a, HDumpApp *b) {
        return [a.bundleID localizedCaseInsensitiveCompare:b.bundleID];
    }];
    return HDDiscoveryContinues(error)?sorted:nil;
}

HDumpApp *HDResolveApp(NSString *target, NSError **error) {
    NSError *discoveryError=nil;
    NSArray<HDumpApp *> *apps = HDInstalledApps(&discoveryError);
    // An explicit path may bypass an unrelated unreadable discovery root, but
    // cancellation must not fall through and start another round of I/O.
    if(!HDDiscoveryContinues(error))return nil;
    for (HDumpApp *app in apps) {
        if(!HDDiscoveryContinues(error))return nil;
        if([app.bundleID isEqualToString:target] || [app.path isEqualToString:target] || ([target hasPrefix:@"/"] && [app.path isEqualToString:HDCanonicalExistingPath(target)]))return HDDiscoveryContinues(error)?app:nil;
    }
    if(!HDDiscoveryContinues(error))return nil;
    NSString *view = HDHostPathForRead(target);
    BOOL dir = NO;
    if ([[target.pathExtension lowercaseString] isEqualToString:@"app"] && [NSFileManager.defaultManager fileExistsAtPath:view isDirectory:&dir] && dir) {
        NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:[view stringByAppendingPathComponent:@"Info.plist"]];
        NSString *exeName = HDExecutableName(info[@"CFBundleExecutable"]);
        if (exeName) {
            HDumpApp *app = [HDumpApp new];
            app.bundleID = HDReadString(info[@"CFBundleIdentifier"], target.lastPathComponent.stringByDeletingPathExtension);
            app.name = HDReadString(info[@"CFBundleDisplayName"], HDReadString(info[@"CFBundleName"], app.bundleID));
            app.version = HDReadString(info[@"CFBundleShortVersionString"], @"?");
            app.path = HDCanonicalExistingPath(view);
            app.executable = HDCanonicalExistingPath([view stringByAppendingPathComponent:exeName]);
            uint32_t crypt=0;
            app.encrypted = HDInspectMachO(app.executable,NULL,&crypt,NULL)?(crypt!=0?@YES:@NO):nil;
            return HDDiscoveryContinues(error)?app:nil;
        }
    }
    if(!HDDiscoveryContinues(error))return nil;
    if (error) *error = discoveryError?:HDError(66,[NSString stringWithFormat:@"No installed app matches '%@'.",target]);
    return nil;
}

NSString *HDImageBaseName(NSString *path) {
    NSString *name = path.lastPathComponent;
    if ([name hasSuffix:@".dylib"]) return [name stringByDeletingPathExtension];
    if ([name hasSuffix:@".framework"]) return [name stringByDeletingPathExtension];
    return name;
}

NSString *HDImageNameFromFrameworkPath(NSString *path) {
    NSString *current = path;
    while (current.length > 1) {
        if ([current.pathExtension.lowercaseString isEqualToString:@"framework"]) {
            NSString *infoPath = [current stringByAppendingPathComponent:@"Info.plist"];
            NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:infoPath];
            NSString *exe = HDExecutableName(info[@"CFBundleExecutable"]);
            if (exe) return exe;
            return current.lastPathComponent.stringByDeletingPathExtension;
        }
        current = current.stringByDeletingLastPathComponent;
    }
    return path.lastPathComponent;
}

static BOOL HDAddImage(NSMutableArray<HDumpImage *> *images, NSString *name, NSString *path, NSString *kind, NSError **error) {
    if (!path.length || !HDIsMachO(path)) return YES;
    NSString *canonical = HDCanonicalExistingPath(path);
    for (HDumpImage *image in images) if ([image.path isEqualToString:canonical]) return YES;
    if(images.count>=4096){if(error)*error=HDError(65,@"Application contains more than 4096 images; refusing an incomplete image list.");return NO;}
    HDumpImage *image = [HDumpImage new]; image.name = name.length ? name : HDImageBaseName(path); image.path = canonical; image.kind = kind;
    [images addObject:image];return YES;
}

NSString *HDExecutableForBundle(NSString *bundlePath) {
    NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:[HDHostPath(bundlePath) stringByAppendingPathComponent:@"Info.plist"]];
    NSString *executable = HDExecutableName(info[@"CFBundleExecutable"] ?: bundlePath.lastPathComponent.stringByDeletingPathExtension);
    if(!executable)return nil;
    NSString *path = [bundlePath stringByAppendingPathComponent:executable];
    if (HDIsMachO(path)) return path;
    NSString *versions = [bundlePath stringByAppendingPathComponent:@"Versions/Current"];
    path = [versions stringByAppendingPathComponent:executable];
    return HDIsMachO(path) ? path : nil;
}

static NSArray<NSString *> *HDImageDirectoryEntries(NSString *path,BOOL optional,NSError **error) {
    struct stat st;
    if(lstat(path.fileSystemRepresentation,&st)!=0){
        if(optional && errno==ENOENT)return @[];
        if(error)*error=HDError(74,[NSString stringWithFormat:@"Cannot inspect application image directory %@: %s",path,strerror(errno)]);return nil;
    }
    if(!S_ISDIR(st.st_mode)){if(error)*error=HDError(74,[@"Application image directory is linked or not a directory: " stringByAppendingString:path]);return nil;}
    NSError *failure=nil;
    NSArray *entries=[NSFileManager.defaultManager contentsOfDirectoryAtPath:path error:&failure];
    if(!entries){if(error)*error=HDError(74,[NSString stringWithFormat:@"Cannot enumerate application image directory %@: %@",path,failure.localizedDescription?:@"Read failed"]);return nil;}
    return [entries sortedArrayUsingSelector:@selector(compare:)];
}
static BOOL HDAddBundleDylibs(NSString *bundle,NSString *host,NSMutableArray<HDumpImage *> *images,NSError **error) {
    if(!HDDiscoveryContinues(error))return NO;
    NSString *view=HDHostPathForRead(bundle);
    NSArray *entries=HDImageDirectoryEntries(view,NO,error);
    if(!HDDiscoveryContinues(error) || !entries)return NO;
    for(NSString *entry in entries){
        if(!HDDiscoveryContinues(error))return NO;
        if(![entry.pathExtension.lowercaseString isEqualToString:@"dylib"])continue;
        NSString *path=[view stringByAppendingPathComponent:entry];struct stat st;
        if(lstat(path.fileSystemRepresentation,&st)!=0)continue;
        if(!S_ISREG(st.st_mode))continue;
        NSUInteger before=images.count;
        if(!HDAddImage(images,HDImageBaseName(entry),path,@"dylib",error))return NO;
        if(images.count>before)images.lastObject.hostExecutable=HDCanonicalExistingPath(host);
    }
    return HDDiscoveryContinues(error);
}
static BOOL HDWalkImages(NSString *root, NSString *host, NSMutableArray<HDumpImage *> *images, NSUInteger depth, BOOL optional, NSError **error) {
    if(!HDDiscoveryContinues(error))return NO;
    if(!host.length){if(error)*error=HDError(65,@"Application image has no valid executable host.");return NO;}
    // Like the first device build: stop at the depth cap and skip unreadable
    // nested directories; only a broken top-level bundle directory is fatal.
    if(depth>10)return YES;
    NSError *listError=nil;
    NSArray<NSString *> *entries=HDImageDirectoryEntries(root,optional,&listError);
    // Keep the device's tolerant nested-directory policy for filesystem errors,
    // while an observed stop always propagates out of the recursive walk.
    if(!HDDiscoveryContinues(error))return NO;
    if(!entries){if(depth>0)return YES;if(error)*error=listError;return NO;}
    for (NSString *entry in entries) {
        if(!HDDiscoveryContinues(error))return NO;
        if ([entry hasPrefix:@"."]) continue;
        NSString *path = [root stringByAppendingPathComponent:entry];
        struct stat st;
        if(lstat(path.fileSystemRepresentation,&st)!=0)continue;
        if(S_ISLNK(st.st_mode))continue;
        if(S_ISDIR(st.st_mode) && ([entry.pathExtension.lowercaseString isEqualToString:@"lproj"] || [entry isEqualToString:@"_CodeSignature"]))continue;
        BOOL isDir=S_ISDIR(st.st_mode);
        NSUInteger before=images.count;
        NSString *ext = entry.pathExtension.lowercaseString;
        if (isDir && [ext isEqualToString:@"framework"]) {
            NSString *binary = HDExecutableForBundle(path);
            if(!HDAddImage(images, HDImageNameFromFrameworkPath(path), binary, @"framework",error) || !HDWalkImages(path, host, images, depth+1,NO,error))return NO;
        } else if (isDir && [ext isEqualToString:@"appex"]) {
            NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:[path stringByAppendingPathComponent:@"Info.plist"]];
            NSString *exe = HDExecutableName(info[@"CFBundleExecutable"]);
            NSString *binary = exe ? [path stringByAppendingPathComponent:exe] : nil;
            if(!HDAddImage(images, exe ?: entry.stringByDeletingPathExtension, binary, @"appex",error))return NO;
            if(images.count>before)images.lastObject.hostExecutable=HDCanonicalExistingPath(binary);
            // An extension's root dylibs and nested bundles need its own host.
            // Keep resource directories outside the executable image inventory.
            if(binary.length && HDIsMachO(binary)){
                if(!HDWalkImages([path stringByAppendingPathComponent:@"Frameworks"],binary,images,depth+1,YES,error) ||
                   !HDWalkImages([path stringByAppendingPathComponent:@"PlugIns"],binary,images,depth+1,YES,error) ||
                   !HDAddBundleDylibs(path,binary,images,error))return NO;
            }
        } else if (isDir) {
            if(!HDWalkImages(path,host,images,depth+1,NO,error))return NO;
        } else if ([ext isEqualToString:@"dylib"]) {
            if(!HDAddImage(images,HDImageBaseName(entry),path,@"dylib",error))return NO;
        }
        for(NSUInteger i=before;i<images.count;i++)if(!images[i].hostExecutable)images[i].hostExecutable=HDCanonicalExistingPath(host);
    }
    return YES;
}

NSArray<HDumpImage *> *HDImagesForApp(HDumpApp *app,NSError **error) {
    if(!HDDiscoveryContinues(error))return nil;
    NSMutableArray<HDumpImage *> *images = [NSMutableArray array];
    if(!HDInspectMachO(app.executable,NULL,NULL,error))return nil;
    if(!HDAddImage(images, app.executable.lastPathComponent, app.executable, @"main",error))return nil;
    if(!images.count){if(error)*error=HDError(65,@"Application main executable changed during image enumeration.");return nil;}
    // Use the canonical main path as the host for every app image so a
    // /var vs /private/var spelling cannot split one app into two injection jobs.
    NSString *host = images.firstObject.path;
    NSString *frameworks = [app.path stringByAppendingPathComponent:@"Frameworks"];
    images.firstObject.hostExecutable=host;
    if(!HDWalkImages(HDHostPathForRead(frameworks),host,images,0,YES,error))return nil;
    NSString *plugins = [app.path stringByAppendingPathComponent:@"PlugIns"];
    if(!HDWalkImages(HDHostPathForRead(plugins),host,images,0,YES,error))return nil;
    if(!HDAddBundleDylibs(app.path,host,images,error))return nil;
    return HDDiscoveryContinues(error)?images:nil;
}

NSString *HDSharedCachePath(void) {
    NSArray *candidates = @[@"/System/Library/Caches/com.apple.dyld/dyld_shared_cache_arm64e",
                             @"/private/preboot/Cryptexes/OS/System/Library/dyld/dyld_shared_cache_arm64e",
                             @"/private/preboot/Cryptexes/OS/System/Library/Caches/com.apple.dyld/dyld_shared_cache_arm64e",
                             @"/System/Cryptexes/OS/System/Library/dyld/dyld_shared_cache_arm64e",
                             @"/System/Library/dyld/dyld_shared_cache_arm64e"];
    for (NSString *path in candidates) {
        // Compatibility links may lead to a cache, but an earlier directory or
        // special file must not hide a later usable candidate or block on open.
        int fd=open(HDHostPathForRead(path).fileSystemRepresentation,O_RDONLY|O_CLOEXEC|O_NONBLOCK);
        if(fd<0)continue;
        struct stat st;BOOL readableFile=fstat(fd,&st)==0 && S_ISREG(st.st_mode);
        close(fd);
        if(readableFile)return HDCanonicalExistingPath(path);
    }
    return nil;
}

static BOOL HDMatchesImageName(NSString *path, NSString *name) {
    if([path isEqualToString:name])return YES;
    NSString *base = path.lastPathComponent;
    if ([base isEqualToString:name] || [[base stringByDeletingPathExtension] isEqualToString:name]) return YES;
    NSString *frameworkName = HDImageNameFromFrameworkPath(path);
    return [frameworkName isEqualToString:name];
}

// Stable version-1 prefix of dyld_shared_cache_dylib_text_info from Apple's dyld_priv.h.
// Resolve the optional API dynamically so disk inventory still works when it is unavailable.
struct HDCacheTextInfo {
    uint64_t version, loadAddressUnslid, textSegmentSize;
    uuid_t dylibUuid;
    const char *path;
};
static NSArray<NSString *> *HDSharedCacheImages(NSError **error) {
    static NSArray<NSString *> *paths;static NSError *failure;static dispatch_once_t once;
    dispatch_once(&once, ^{
        typedef bool (*UUIDFn)(uuid_t);
        typedef int (*IterateFn)(const uuid_t,void (^)(const struct HDCacheTextInfo *));
        UUIDFn getUUID=(UUIDFn)dlsym(RTLD_DEFAULT,"_dyld_get_shared_cache_uuid");
        IterateFn iterate=(IterateFn)dlsym(RTLD_DEFAULT,"dyld_shared_cache_iterate_text");
        NSMutableSet *found=[NSMutableSet set];uuid_t uuid;__block BOOL overflow=NO;
        if(getUUID && iterate && getUUID(uuid)){
            int status=iterate(uuid,^(const struct HDCacheTextInfo *info){
                if(!info || info->version<1 || !info->path || info->path[0]!='/')return;
                NSString *path=[NSString stringWithUTF8String:info->path];
                if(!path || [found containsObject:path])return;
                if(found.count>=100000){overflow=YES;return;}[found addObject:path];
            });
            if(status!=0)[found removeAllObjects];
            else if(overflow)failure=HDError(65,@"Shared-cache inventory exceeds 100000 images; refusing an incomplete system list.");
        }
        paths=[found.allObjects sortedArrayUsingSelector:@selector(compare:)];
    });
    if(failure){if(error)*error=failure;return nil;}return paths;
}
static BOOL HDAddSystemImage(NSMutableDictionary<NSString *,HDumpImage *> *images,NSString *path,NSString *kind,NSError **error) {
    if(images[path])return YES;
    if(images.count>=100000){if(error)*error=HDError(65,@"System inventory exceeds 100000 images; refusing an incomplete list.");return NO;}
    HDumpImage *image=[HDumpImage new];image.path=path;image.name=HDImageBaseName(path);image.kind=kind;
    images[path]=image;return YES;
}
static BOOL HDSearchSystemTree(NSString *path, NSMutableDictionary<NSString *,HDumpImage *> *images, NSUInteger depth, BOOL optional, NSError **error) {
    if(!HDDiscoveryContinues(error))return NO;
    NSString *view = HDHostPathForRead(path);
    NSFileManager *fm = NSFileManager.defaultManager;
    struct stat root;
    if(stat(view.fileSystemRepresentation,&root)!=0){
        if(depth>0 || (optional && errno==ENOENT))return YES;
        if(error)*error=HDError(74,[NSString stringWithFormat:@"Cannot inspect system directory %@: %s",path,strerror(errno)]);return NO;
    }
    if(!S_ISDIR(root.st_mode)){if(depth>0)return YES;if(error)*error=HDError(74,[@"System image root is not a directory: " stringByAppendingString:path]);return NO;}
    // Real iOS framework trees nest resources, XPC services and bundles well past
    // eight levels. Images live near the top; stop descending instead of failing
    // the whole inventory (the shared-cache list is already complete).
    if(depth>8)return YES;
    NSError *failure=nil;
    NSArray *entries=[[fm contentsOfDirectoryAtPath:view error:&failure] sortedArrayUsingSelector:@selector(compare:)];
    if(!HDDiscoveryContinues(error))return NO;
    // A protected subdirectory deep in a system tree must not hide every other image.
    if(!entries && depth>0)return YES;
    if(!entries){if(error)*error=HDError(74,[NSString stringWithFormat:@"Cannot enumerate system directory %@: %@",path,failure.localizedDescription?:@"Read failed"]);return NO;}
    for (NSString *entry in entries) {
        if(!HDDiscoveryContinues(error))return NO;
        if ([entry hasPrefix:@"."]) continue;
        NSString *child = [view stringByAppendingPathComponent:entry];
        struct stat st;
        if(lstat(child.fileSystemRepresentation,&st)!=0)continue;
        if(S_ISLNK(st.st_mode))continue;
        BOOL childDir=S_ISDIR(st.st_mode);
        NSString *logical=[path stringByAppendingPathComponent:entry];
        NSString *ext = entry.pathExtension.lowercaseString;
        if (childDir && [ext isEqualToString:@"framework"]) {
            NSString *binary = [logical stringByAppendingPathComponent:HDImageNameFromFrameworkPath(child)];
            if(!HDAddSystemImage(images,binary,@"framework",error))return NO;
        } else if (S_ISREG(st.st_mode) && [ext isEqualToString:@"dylib"]) {
            if(!HDAddSystemImage(images,logical,@"dylib",error))return NO;
        }
        if(childDir && ([ext isEqualToString:@"lproj"] || [entry isEqualToString:@"_CodeSignature"]))continue;
        if(childDir && !HDSearchSystemTree(logical,images,depth+1,NO,error))return NO;
    }
    return YES;
}

NSArray<HDumpImage *> *HDSystemImages(NSError **error) {
    if(!HDDiscoveryContinues(error))return nil;
    NSMutableDictionary<NSString *,HDumpImage *> *images=[NSMutableDictionary dictionary];
    NSArray *cached=HDSharedCacheImages(error);
    if(!HDDiscoveryContinues(error) || !cached)return nil;
    for(NSString *path in cached){
        if(!HDDiscoveryContinues(error) || !HDAddSystemImage(images,path,@"shared-cache",error))return nil;
    }
    for(NSString *root in @[@"/System/Library/Frameworks",@"/System/Library/PrivateFrameworks",@"/usr/lib"])
        if(!HDSearchSystemTree(root,images,0,YES,error))return nil;
    NSArray *sorted=[images.allValues sortedArrayUsingComparator:^NSComparisonResult(HDumpImage *a,HDumpImage *b){
        NSComparisonResult order=[a.name localizedCaseInsensitiveCompare:b.name];
        return order==NSOrderedSame?[a.path compare:b.path]:order;
    }];
    return HDDiscoveryContinues(error)?sorted:nil;
}
NSString *HDResolveSharedCacheImage(NSString *name,NSError **error) {
    if (!name.length) return nil;
    NSError *discoveryError=nil;NSArray<HDumpImage *> *inventory=HDSystemImages(&discoveryError);
    if(!HDDiscoveryContinues(error))return nil;
    // A short name cannot be proven unique from a failed inventory. Explicit
    // install paths can still be resolved independently of another root's error.
    if(!inventory && !name.isAbsolutePath){if(error)*error=discoveryError;return nil;}
    NSMutableOrderedSet<NSString *> *matches=[NSMutableOrderedSet orderedSet];
    for(HDumpImage *image in inventory){
        if(!HDDiscoveryContinues(error))return nil;
        if([image.path isEqualToString:name])return image.path;
        if(HDMatchesImageName(image.path,name))[matches addObject:image.path];
    }
    uint32_t count = _dyld_image_count();
    for (uint32_t i = 0; i < count; i++) {
        if(!HDDiscoveryContinues(error))return nil;
        const char *p = _dyld_get_image_name(i);
        if(p && [@(p) isEqualToString:name])return @(p);
        if(p && HDMatchesImageName(@(p),name))[matches addObject:@(p)];
    }
    if(!HDDiscoveryContinues(error))return nil;
    if(matches.count==1)return matches.firstObject;
    if(matches.count>1){
        if(error)*error=HDError(64,[NSString stringWithFormat:@"Image name '%@' is ambiguous. Use a full path from hdump list system --json.",name]);
        return nil;
    }
    if([name hasPrefix:@"/System/"] || [name hasPrefix:@"/usr/lib/"])return name;
    if(![name containsString:@"/"] && [name hasSuffix:@".dylib"])return [@"/usr/lib" stringByAppendingPathComponent:name];
    if(discoveryError && error)*error=discoveryError;
    return nil;
}
