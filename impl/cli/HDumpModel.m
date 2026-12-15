#import "HDumpModel.h"
#import <mach-o/loader.h>
#import <mach-o/dyld.h>
#import <sys/stat.h>
#import <dirent.h>
#import <limits.h>
#import <unistd.h>

@implementation HDumpImage @end
@implementation HDumpApp @end

static NSString *HDReadString(id value, NSString *fallback) {
    if ([value isKindOfClass:NSString.class] && [value length]) return value;
    return fallback;
}

static NSString *HDHostPathForRead(NSString *path) {
    struct stat root, rootfs;
    if (stat("/rootfs", &rootfs) == 0 && stat("/", &root) == 0 &&
        (root.st_dev != rootfs.st_dev || root.st_ino != rootfs.st_ino) &&
        ![path isEqualToString:@"/rootfs"] && ![path hasPrefix:@"/rootfs/"]) {
        return [@"/rootfs" stringByAppendingString:path];
    }
    return path;
}

static NSString *HDCanonicalExistingPath(NSString *path) {
    char buffer[PATH_MAX];
    NSString *view = HDHostPathForRead(path);
    if (realpath(view.fileSystemRepresentation, buffer) != NULL) return @(buffer);
    if (realpath(path.fileSystemRepresentation, buffer) != NULL) return @(buffer);
    return path.stringByStandardizingPath;
}

BOOL HDMachOIsEncrypted(NSString *path, uint32_t *cryptID) {
    if (cryptID) *cryptID = 0;
    int fd = open(HDHostPathForRead(path).fileSystemRepresentation, O_RDONLY | O_CLOEXEC);
    if (fd < 0) return NO;
    struct stat st;
    if (fstat(fd, &st) != 0 || st.st_size < (off_t)sizeof(struct mach_header)) { close(fd); return NO; }
    uint32_t magic = 0;
    if (pread(fd, &magic, sizeof(magic), 0) != sizeof(magic)) { close(fd); return NO; }
    BOOL is64 = (magic == MH_MAGIC_64 || magic == MH_CIGAM_64 || magic == FAT_MAGIC || magic == FAT_CIGAM || magic == FAT_MAGIC_64 || magic == FAT_CIGAM_64);
    if (magic == FAT_MAGIC || magic == FAT_CIGAM || magic == FAT_MAGIC_64 || magic == FAT_CIGAM_64) {
        // Inspect the first arm64/arm64e slice. iOS installed executables are normally thin.
        uint32_t nfat = 0;
        if (pread(fd, &nfat, sizeof(nfat), sizeof(uint32_t)) != sizeof(nfat)) { close(fd); return NO; }
        nfat = OSSwapBigToHostInt32(nfat);
        if (nfat > 64) { close(fd); return NO; }
        off_t table = (off_t)sizeof(struct fat_header);
        for (uint32_t i = 0; i < nfat; i++) {
            struct fat_arch_64 a64;
            struct fat_arch a32;
            cpu_type_t cpu = 0; off_t offset = 0;
            if (magic == FAT_MAGIC_64 || magic == FAT_CIGAM_64) {
                if (pread(fd, &a64, sizeof(a64), table + (off_t)i * sizeof(a64)) != sizeof(a64)) continue;
                cpu = (cpu_type_t)OSSwapBigToHostInt32(a64.cputype);
                offset = (off_t)OSSwapBigToHostInt64(a64.offset);
            } else {
                if (pread(fd, &a32, sizeof(a32), table + (off_t)i * sizeof(a32)) != sizeof(a32)) continue;
                cpu = (cpu_type_t)OSSwapBigToHostInt32(a32.cputype);
                offset = (off_t)OSSwapBigToHostInt32(a32.offset);
            }
            if (cpu == CPU_TYPE_ARM64) {
                if (pread(fd, &magic, sizeof(magic), offset) != sizeof(magic)) break;
                is64 = YES;
                break;
            }
        }
    }
    if (magic == MH_CIGAM_64 || magic == MH_CIGAM) magic = OSSwapInt32(magic);
    BOOL encrypted = NO;
    if (magic == MH_MAGIC_64 || magic == MH_MAGIC) {
        uint32_t ncmds = 0;
        off_t headerSize = is64 ? sizeof(struct mach_header_64) : sizeof(struct mach_header);
        if (pread(fd, &ncmds, sizeof(ncmds), 16) == sizeof(ncmds) && ncmds <= 65536) {
            off_t off = headerSize;
            for (uint32_t i = 0; i < ncmds; i++) {
                struct load_command lc;
                if (pread(fd, &lc, sizeof(lc), off) != sizeof(lc) || lc.cmdsize < sizeof(lc) || off + lc.cmdsize > st.st_size) break;
                if (lc.cmd == (is64 ? LC_ENCRYPTION_INFO_64 : LC_ENCRYPTION_INFO) && lc.cmdsize >= sizeof(struct encryption_info_command)) {
                    struct encryption_info_command ec;
                    if (pread(fd, &ec, sizeof(ec), off) == sizeof(ec)) {
                        if (cryptID) *cryptID = ec.cryptid;
                        encrypted = ec.cryptid != 0;
                    }
                    break;
                }
                off += lc.cmdsize;
            }
        }
    }
    close(fd);
    return encrypted;
}

BOOL HDIsMachO(NSString *path) {
    uint32_t magic = 0;
    int fd = open(HDHostPathForRead(path).fileSystemRepresentation, O_RDONLY | O_CLOEXEC);
    if (fd < 0) return NO;
    ssize_t n = read(fd, &magic, sizeof(magic)); close(fd);
    return n == sizeof(magic) && (magic == MH_MAGIC || magic == MH_MAGIC_64 || magic == MH_CIGAM || magic == MH_CIGAM_64 ||
           magic == FAT_MAGIC || magic == FAT_CIGAM || magic == FAT_MAGIC_64 || magic == FAT_CIGAM_64);
}

static NSArray<NSString *> *HDAppRoots(void) {
    return @[@"/Applications", @"/private/var/containers/Bundle/Application", @"/var/containers/Bundle/Application"];
}

static void HDWalkApps(NSString *directory, NSMutableArray<HDumpApp *> *result, NSUInteger depth) {
    if (depth > 5 || result.count > 10000) return;
    NSString *view = HDHostPathForRead(directory);
    NSFileManager *fm = NSFileManager.defaultManager;
    BOOL isDir = NO;
    if (![fm fileExistsAtPath:view isDirectory:&isDir] || !isDir) return;
    NSArray<NSString *> *entries = [fm contentsOfDirectoryAtPath:view error:nil];
    for (NSString *entry in entries) {
        if ([entry hasPrefix:@"."]) continue;
        NSString *candidate = [view stringByAppendingPathComponent:entry];
        BOOL childDir = NO;
        if (![fm fileExistsAtPath:candidate isDirectory:&childDir] || !childDir) continue;
        NSString *infoPath = [candidate stringByAppendingPathComponent:@"Info.plist"];
        NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:infoPath];
        if ([entry.pathExtension.lowercaseString isEqualToString:@"app"] && [info isKindOfClass:NSDictionary.class]) {
            NSString *bundleID = HDReadString(info[@"CFBundleIdentifier"], nil);
            NSString *exeName = HDReadString(info[@"CFBundleExecutable"], nil);
            if (bundleID && exeName) {
                HDumpApp *app = [HDumpApp new];
                app.bundleID = bundleID;
                app.name = HDReadString(info[@"CFBundleDisplayName"], HDReadString(info[@"CFBundleName"], bundleID));
                app.version = HDReadString(info[@"CFBundleShortVersionString"], HDReadString(info[@"CFBundleVersion"], @"?"));
                app.path = HDCanonicalExistingPath(candidate);
                app.executable = HDCanonicalExistingPath([candidate stringByAppendingPathComponent:exeName]);
                app.encrypted = HDMachOIsEncrypted(app.executable, NULL);
                [result addObject:app];
            }
            continue;
        }
        if (![entry.pathExtension.lowercaseString isEqualToString:@"framework"] && ![entry.pathExtension.lowercaseString isEqualToString:@"appex"]) {
            HDWalkApps(candidate, result, depth + 1);
        }
    }
}

NSArray<HDumpApp *> *HDInstalledApps(NSError **error) {
    NSMutableArray<HDumpApp *> *apps = [NSMutableArray array];
    for (NSString *root in HDAppRoots()) HDWalkApps(root, apps, 0);
    NSMutableDictionary<NSString *, HDumpApp *> *unique = [NSMutableDictionary dictionary];
    for (HDumpApp *app in apps) if (!unique[app.bundleID]) unique[app.bundleID] = app;
    NSArray *sorted = [unique.allValues sortedArrayUsingComparator:^NSComparisonResult(HDumpApp *a, HDumpApp *b) {
        return [a.bundleID.localizedCaseInsensitiveCompare(b.bundleID)];
    }];
    if (sorted.count == 0 && error) *error = [NSError errorWithDomain:@"HeaderDump" code:3 userInfo:@{NSLocalizedDescriptionKey:@"No installed applications were found in the standard iOS app locations."}];
    return sorted;
}

HDumpApp *HDResolveApp(NSString *target, NSError **error) {
    NSArray<HDumpApp *> *apps = HDInstalledApps(nil);
    for (HDumpApp *app in apps) if ([app.bundleID isEqualToString:target] || [app.path isEqualToString:target] || [app.path.lastPathComponent isEqualToString:target.lastPathComponent]) return app;
    NSString *view = HDHostPathForRead(target);
    BOOL dir = NO;
    if ([[target.pathExtension lowercaseString] isEqualToString:@"app"] && [NSFileManager.defaultManager fileExistsAtPath:view isDirectory:&dir] && dir) {
        NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:[view stringByAppendingPathComponent:@"Info.plist"]];
        NSString *exeName = HDReadString(info[@"CFBundleExecutable"], nil);
        if (exeName) {
            HDumpApp *app = [HDumpApp new];
            app.bundleID = HDReadString(info[@"CFBundleIdentifier"], target.lastPathComponent.stringByDeletingPathExtension);
            app.name = HDReadString(info[@"CFBundleDisplayName"], HDReadString(info[@"CFBundleName"], app.bundleID));
            app.version = HDReadString(info[@"CFBundleShortVersionString"], @"?");
            app.path = HDCanonicalExistingPath(view);
            app.executable = HDCanonicalExistingPath([view stringByAppendingPathComponent:exeName]);
            app.encrypted = HDMachOIsEncrypted(app.executable, NULL);
            return app;
        }
    }
    if (error) *error = [NSError errorWithDomain:@"HeaderDump" code:4 userInfo:@{NSLocalizedDescriptionKey:[NSString stringWithFormat:@"No installed app matches '%@'.", target]}];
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
            NSString *exe = HDReadString(info[@"CFBundleExecutable"], nil);
            if (exe) return exe;
            return current.lastPathComponent.stringByDeletingPathExtension;
        }
        current = current.stringByDeletingLastPathComponent;
    }
    return path.lastPathComponent;
}

static void HDAddImage(NSMutableArray<HDumpImage *> *images, NSString *name, NSString *path, NSString *kind) {
    if (!path.length || !HDIsMachO(path)) return;
    NSString *canonical = HDCanonicalExistingPath(path);
    for (HDumpImage *image in images) if ([image.path isEqualToString:canonical]) return;
    HDumpImage *image = [HDumpImage new]; image.name = name.length ? name : HDImageBaseName(path); image.path = canonical; image.kind = kind;
    [images addObject:image];
}

static NSString *HDFrameworkExecutable(NSString *bundlePath) {
    NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:[bundlePath stringByAppendingPathComponent:@"Info.plist"]];
    NSString *executable = HDReadString(info[@"CFBundleExecutable"], bundlePath.lastPathComponent.stringByDeletingPathExtension);
    NSString *path = [bundlePath stringByAppendingPathComponent:executable];
    if (HDIsMachO(path)) return path;
    NSString *versions = [bundlePath stringByAppendingPathComponent:@"Versions/Current"];
    path = [versions stringByAppendingPathComponent:executable];
    return HDIsMachO(path) ? path : nil;
}

static void HDWalkImages(NSString *root, NSString *bundleRoot, NSMutableArray<HDumpImage *> *images, NSUInteger depth) {
    if (depth > 10) return;
    NSFileManager *fm = NSFileManager.defaultManager;
    NSArray<NSString *> *entries = [fm contentsOfDirectoryAtPath:root error:nil];
    for (NSString *entry in entries) {
        if ([entry hasPrefix:@"."]) continue;
        NSString *path = [root stringByAppendingPathComponent:entry];
        BOOL isDir = NO;
        [fm fileExistsAtPath:path isDirectory:&isDir];
        NSString *ext = entry.pathExtension.lowercaseString;
        if (isDir && [ext isEqualToString:@"framework"]) {
            NSString *binary = HDFrameworkExecutable(path);
            HDAddImage(images, HDImageNameFromFrameworkPath(path), binary, @"framework");
            HDWalkImages(path, bundleRoot, images, depth + 1);
        } else if (isDir && [ext isEqualToString:@"appex"]) {
            NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:[path stringByAppendingPathComponent:@"Info.plist"]];
            NSString *exe = HDReadString(info[@"CFBundleExecutable"], nil);
            NSString *binary = exe ? [path stringByAppendingPathComponent:exe] : nil;
            HDAddImage(images, exe ?: entry.stringByDeletingPathExtension, binary, @"appex");
            HDWalkImages([path stringByAppendingPathComponent:@"Frameworks"], bundleRoot, images, depth + 1);
        } else if (isDir) {
            HDWalkImages(path, bundleRoot, images, depth + 1);
        } else if ([ext isEqualToString:@"dylib"]) {
            HDAddImage(images, HDImageBaseName(entry), path, @"dylib");
        }
    }
}

NSArray<HDumpImage *> *HDImagesForApp(HDumpApp *app) {
    NSMutableArray<HDumpImage *> *images = [NSMutableArray array];
    HDAddImage(images, app.executable.lastPathComponent, app.executable, @"main");
    NSString *frameworks = [app.path stringByAppendingPathComponent:@"Frameworks"];
    HDWalkImages(HDHostPathForRead(frameworks), app.path, images, 0);
    NSString *plugins = [app.path stringByAppendingPathComponent:@"PlugIns"];
    HDWalkImages(HDHostPathForRead(plugins), app.path, images, 0);
    return images;
}

NSString *HDSharedCachePath(void) {
    NSArray *candidates = @[@"/System/Library/Caches/com.apple.dyld/dyld_shared_cache_arm64e",
                             @"/private/preboot/Cryptexes/OS/System/Library/dyld/dyld_shared_cache_arm64e",
                             @"/System/Library/dyld/dyld_shared_cache_arm64e"];
    for (NSString *path in candidates) if ([[NSFileManager defaultManager] fileExistsAtPath:HDHostPathForRead(path)]) return HDCanonicalExistingPath(path);
    return nil;
}

static BOOL HDMatchesImageName(NSString *path, NSString *name) {
    NSString *base = path.lastPathComponent;
    if ([base isEqualToString:name] || [[base stringByDeletingPathExtension] isEqualToString:name]) return YES;
    NSString *frameworkName = HDImageNameFromFrameworkPath(path);
    return [frameworkName isEqualToString:name];
}

static void HDSearchSystemTree(NSString *path, NSString *wanted, NSMutableArray<NSString *> *matches, NSUInteger depth) {
    if (depth > 8 || matches.count > 4) return;
    NSString *view = HDHostPathForRead(path);
    NSFileManager *fm = NSFileManager.defaultManager;
    BOOL dir = NO;
    if (![fm fileExistsAtPath:view isDirectory:&dir] || !dir) return;
    for (NSString *entry in [fm contentsOfDirectoryAtPath:view error:nil]) {
        if ([entry hasPrefix:@"."]) continue;
        NSString *child = [view stringByAppendingPathComponent:entry]; BOOL childDir = NO;
        [fm fileExistsAtPath:child isDirectory:&childDir];
        NSString *ext = entry.pathExtension.lowercaseString;
        if (childDir && [ext isEqualToString:@"framework"]) {
            NSString *binary = HDFrameworkExecutable(child);
            if (binary && HDMatchesImageName(binary, wanted)) [matches addObject:HDCanonicalExistingPath(binary)];
        } else if (!childDir && [ext isEqualToString:@"dylib"] && HDMatchesImageName(child, wanted)) {
            [matches addObject:HDCanonicalExistingPath(child)];
        } else if (childDir) HDSearchSystemTree(child, wanted, matches, depth + 1);
    }
}

NSString *HDResolveSharedCacheImage(NSString *name) {
    if (!name.length) return nil;
    uint32_t count = _dyld_image_count();
    for (uint32_t i = 0; i < count; i++) {
        const char *p = _dyld_get_image_name(i);
        if (p && HDMatchesImageName(@(p), name)) return @(p);
    }
    NSMutableArray *matches = [NSMutableArray array];
    HDSearchSystemTree(@"/System/Library/Frameworks", name, matches, 0);
    HDSearchSystemTree(@"/System/Library/PrivateFrameworks", name, matches, 0);
    HDSearchSystemTree(@"/usr/lib", name, matches, 0);
    return matches.firstObject;
}
