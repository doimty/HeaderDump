#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

NSString *HDHostPath(NSString *logicalPath);
NSString *HDJBPath(const char *logicalPath);
NSString *HDDefaultOutputPath(NSString *name, NSString *mode);
BOOL HDPrepareOutputDirectory(NSString *path, NSError **error);
BOOL HDSetMobileCredentials(NSError **error);
BOOL HDWriteZipForDirectory(NSString *directory, NSString **zipPath, NSError **error);
void HDSetProgress(NSUInteger done, NSUInteger total, NSString *item);

NS_ASSUME_NONNULL_END
