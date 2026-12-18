#import <Foundation/Foundation.h>
#include <sys/types.h>
NS_ASSUME_NONNULL_BEGIN
id _Nullable HDCreateProcessAssertion(pid_t pid);
void HDInvalidateProcessAssertion(id _Nullable assertion);
NS_ASSUME_NONNULL_END
