#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
// Each request: {path: exact image path or install name, output: absolute mobile-owned directory}.
typedef void (^HDProgress)(NSUInteger done, NSUInteger total, NSString *item);
nullable NSArray<NSDictionary *> *HDDumpImages(NSArray<NSDictionary *> *requests, HDProgress _Nullable progress, NSError **error);
NS_ASSUME_NONNULL_END
