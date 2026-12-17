#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
// image must be an exact registered dyld image path. Output runs with mobile credentials.
NSDictionary *_Nullable HDGenerateHeaders(NSString *image, NSString *directory, NSError **error);
// Injected hosts supply a deadline predicate. Work checks it between metadata
// units and yields between short batches; expiry returns HeaderDump/124.
NSDictionary *_Nullable HDGenerateHeadersControlled(NSString *image, NSString *directory, BOOL (^_Nullable shouldContinue)(void), NSError **error);
NS_ASSUME_NONNULL_END
