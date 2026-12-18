#import <Foundation/Foundation.h>
#include <stdio.h>
#include <sys/types.h>

NS_ASSUME_NONNULL_BEGIN
#define HD_VERSION "0.1.0"
#define HD_MOBILE_UID 501
#define HD_MOBILE_GID 501
#define HD_JSON_SUMMARY_LIMIT (64u * 1024u * 1024u)
#define HD_REQUESTS_DIRECTORY "/usr/lib/hdump/requests"
NSError *HDError(NSInteger code, NSString *message);
NSString *HDHostPath(NSString *logicalPath);
NSString *HDRealPath(NSString *viewPath);
NSString *_Nullable HDJBPath(const char *logicalPath);
NSString *HDSafeName(NSString *name);
NSString *HDDefaultOutputPath(NSString *name, NSString *mode);
BOOL HDPrepareOutputDirectory(NSString *path, NSError **error);
BOOL HDSetMobileCredentials(NSError **error);
BOOL HDWriteJSON(id object, NSString *path, NSError **error);
id _Nullable HDReadJSON(NSString *path);
id _Nullable HDReadJSONWithLimit(NSString *path, NSUInteger limit, NSError **error);
// Call only after validating the failed marker/summary identity and state.
// Older summaries without an errorCode retain the original software-error code.
NSError *HDRuntimeSummaryError(NSDictionary *summary);
// Completion flags accept JSON booleans and legacy numeric 0/1, with matching tokens.
BOOL HDRuntimeCompletionMatches(id marker, id summary, NSString *token, BOOL success);
// An exclusive .terminal directory owns one pending token record. Completion
// stages it as finishing; a post-stage clock receipt precedes the final claim.
// Expiry competes for pending or finishing. The returned fd lives to exit.
int HDPrepareRuntimeCompletion(NSString *session, NSString *token, NSError **error);
// Stage/final claim return 0 on success, 124 if expiry won, or 74 on I/O error.
int HDStageRuntimeCompletion(int descriptor);
int HDCommitRuntimeCompletion(int descriptor);
// Watchdog claim: NO means final completion won. Otherwise it expires the
// pending/finishing record and returns YES (terminate).
BOOL HDExpireRuntimeCompletion(int descriptor);
// nil means committed with a matching post-stage clock receipt. A timeout
// winner or expired observation returns 124; missing/invalid evidence fails.
NSError *_Nullable HDRuntimeTerminalError(NSString *session, NSString *token);
// Validate the serialized header count and safe unique leaf names before using
// a runtime manifest in filesystem calls. File existence/ownership is checked by the caller.
NSArray<NSString *> *_Nullable HDRuntimeHeaderFiles(NSDictionary *image, NSError **error);
typedef BOOL (^HDArchiveCancellation)(void);
BOOL HDWriteZipForDirectory(NSString *directory, NSString *_Nullable *_Nullable zipPath, HDArchiveCancellation _Nullable cancelled, NSError **error);
NSString *HDProtocolText(NSString *text);
FILE *HDStatusStream(void);
// Local runtime workers keep their original status channel while target library
// initializers and threads use stdout/stderr redirected to /dev/null until exit.
BOOL HDIsolateRuntimeOutput(NSError **error);
void HDSetProgress(NSUInteger done, NSUInteger total, NSString *item);
NS_ASSUME_NONNULL_END
