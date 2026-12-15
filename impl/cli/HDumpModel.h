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
@property(nonatomic) BOOL encrypted;
@end

NSArray<HDumpApp *> *HDInstalledApps(NSError **error);
nullable HDumpApp *HDResolveApp(NSString *target, NSError **error);
NSArray<HDumpImage *> *HDImagesForApp(HDumpApp *app);
BOOL HDMachOIsEncrypted(NSString *path, uint32_t *_Nullable cryptID);
BOOL HDIsMachO(NSString *path);
BOOL HDInspectMachO(NSString *path, uint32_t *_Nullable fileType, uint32_t *_Nullable cryptID, NSError **error);
nullable NSString *HDExecutableForBundle(NSString *path);
nullable NSString *HDSharedCachePath(void);
nullable NSString *HDResolveSharedCacheImage(NSString *name);
nullable NSString *HDImageBaseName(NSString *path);
nullable NSString *HDImageNameFromFrameworkPath(NSString *path);

NS_ASSUME_NONNULL_END
