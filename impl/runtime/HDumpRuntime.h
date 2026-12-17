#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
// Each request: {path: exact image path or install name, output: absolute mobile-owned directory}.
typedef void (^HDProgress)(NSUInteger done, NSUInteger total, NSString *item);
NSArray<NSDictionary *> *_Nullable HDDumpImages(NSArray<NSDictionary *> *requests, HDProgress _Nullable progress, NSError **error);
// Inside a running target, inspect already loaded images only. Loading a new
// framework would execute its initializers and is unnecessary for live metadata.
NSArray<NSDictionary *> *_Nullable HDDumpLoadedImages(NSArray<NSDictionary *> *requests, HDProgress _Nullable progress, BOOL (^shouldContinue)(void), NSError **error);
NS_ASSUME_NONNULL_END
