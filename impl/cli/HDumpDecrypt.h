#import <Foundation/Foundation.h>
#include <stdint.h>

NS_ASSUME_NONNULL_BEGIN
// Shared by inspection and decryption so fat files use the same device-compatible slice.
int HDArm64SliceRank(uint32_t subtype);
// Root only, experimental opt-in; encrypted input is mapped only from a private staged copy.
// src needs an enclosing .app/.appex with SC_Info; dst must be new in a mobile:mobile parent.
BOOL HDDecryptMachO(NSString *src, NSString *dst, NSError **error);
NS_ASSUME_NONNULL_END
