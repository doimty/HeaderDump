#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface HDumpImage : NSObject
@property(nonatomic, copy) NSString *name;
@property(nonatomic, copy) NSString *path;
@property(nonatomic, copy) NSString *kind;
@property(nonatomic, copy) NSString *hostExecutable;
@end

@interface HDumpApp : NSObject
@property(nonatomic, copy) NSString *bundleID;
@property(nonatomic, copy) NSString *name;
@property(nonatomic, copy) NSString *version;
@property(nonatomic, copy) NSString *path;
@property(nonatomic, copy) NSString *executable;
// nil means the executable could not be inspected, not that it is clear.
@property(nonatomic, copy, nullable) NSNumber *encrypted;
@end

NSArray<HDumpApp *> *_Nullable HDInstalledApps(NSError **error);
NSArray<HDumpImage *> *_Nullable HDSystemImages(NSError **error);
HDumpApp *_Nullable HDResolveApp(NSString *target, NSError **error);
NSArray<HDumpImage *> *_Nullable HDImagesForApp(HDumpApp *app, NSError **error);
BOOL HDMachOIsEncrypted(NSString *path, uint32_t *_Nullable cryptID);
BOOL HDIsMachO(NSString *path);
BOOL HDInspectMachO(NSString *path, uint32_t *_Nullable fileType, uint32_t *_Nullable cryptID, NSError **error);
NSString *_Nullable HDMachOArchitecture(NSString *path, NSError **error);
NSString *_Nullable HDExecutableForBundle(NSString *path);
NSString *_Nullable HDSharedCachePath(void);
NSString *_Nullable HDResolveSharedCacheImage(NSString *name, NSError **error);
NSString *_Nullable HDImageBaseName(NSString *path);
NSString *_Nullable HDImageNameFromFrameworkPath(NSString *path);

NS_ASSUME_NONNULL_END
