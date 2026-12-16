#import <Foundation/Foundation.h>
#include <sys/types.h>
NS_ASSUME_NONNULL_BEGIN
// Root supervisor receives job indices + plan digests; paths and arguments are fixed before dropping privileges.
int HDSupervise(pid_t worker, int channel, NSArray<NSDictionary *> *jobs, NSString *runtime, NSString *launcher, NSTimeInterval workerTimeout);
BOOL HDRequestInjectedJob(int channel, NSUInteger index, NSDictionary *job, NSError **error);
BOOL HDRequestFinalization(int channel, NSError **error);
BOOL HDInjectionFailureMaySkipExtension(NSError *_Nullable error);
BOOL HDCollectContainerOutput(NSDictionary *job, NSError **error);
int HDRunTool(NSString *tool, NSArray<NSString *> *arguments, NSArray<NSString *> *environment, NSTimeInterval timeout, NSError **error);
void HDInstallSignalHandlers(void);
BOOL HDMonitorCancellation(NSError **error);
BOOL HDInterrupted(void);
// Used after HDInterrupted(); a generic cancellation without a signal defaults to SIGTERM.
int HDInterruptionStatus(void);
NS_ASSUME_NONNULL_END
