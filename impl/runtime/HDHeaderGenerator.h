#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
// image must be an exact registered dyld image path. Output runs with mobile credentials.
nullable NSDictionary *HDGenerateHeaders(NSString *image, NSString *directory, NSError **error);
NS_ASSUME_NONNULL_END
