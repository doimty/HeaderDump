#import <Foundation/Foundation.h>
#include <sys/types.h>
NS_ASSUME_NONNULL_BEGIN
// FrontBoard launch path (modelled on Frida's iOS spawn): used when the jailbreak's
// posix_spawn hook refuses a direct spawn (RootHide returns 202 after jbdSpawnPatchChild fails).
NSString *_Nullable HDAppBundleIDForExecutable(NSString *executable);
NSString *_Nullable HDAppDataContainer(NSString *bundleID);
BOOL HDLaunchAppViaFBS(NSString *bundleID, NSDictionary<NSString *, NSString *> *environment, pid_t *pid, NSError **error);
BOOL HDLaunchApplicationSuspended(NSString *bundleID, pid_t *pid, NSError **error);
NS_ASSUME_NONNULL_END
