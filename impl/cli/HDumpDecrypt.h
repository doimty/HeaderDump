#import <Foundation/Foundation.h>
#include <stdint.h>

NS_ASSUME_NONNULL_BEGIN
// Shared by inspection and decryption so fat files use the same device-compatible slice.
int HDArm64SliceRank(uint32_t subtype);
// Root only; dst must be new and its parent must be owned by mobile:mobile.
BOOL HDDecryptMachO(NSString *src, NSString *dst, NSError **error);
NS_ASSUME_NONNULL_END
