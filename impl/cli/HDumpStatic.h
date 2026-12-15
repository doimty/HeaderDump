#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
NSString *_Nullable HDLocateIPSW(NSString *searchPath);
// Decryption is opt-in: the supervisor prepares mobile-owned copies; the worker resolves them.
BOOL HDPrepareStaticRequests(NSMutableArray<NSDictionary *> *requests, NSString *output, BOOL supervisor, BOOL decrypt, NSError **error);
BOOL HDStaticDump(NSString *tool, NSArray<NSDictionary *> *requests, NSString *_Nullable cache, NSError **error);
NS_ASSUME_NONNULL_END
