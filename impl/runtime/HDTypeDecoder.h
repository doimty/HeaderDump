#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
@interface HDType : NSObject
@property(nonatomic,copy) NSString *base;
@property(nonatomic,copy) NSString *kind;
@property(nonatomic,strong,nullable) HDType *child;
@property(nonatomic) NSUInteger count;
@property(nonatomic) BOOL objectType;
@property(nonatomic,copy,nullable) NSString *aggregateTag;
- (BOOL)isVoid;
- (NSString *)declaration:(NSString *)name;
- (NSString *)abstractType;
@end
@interface HDTypeDecoder : NSObject
@property(nonatomic,strong,readonly) NSMutableSet<NSString *> *classes;
@property(nonatomic,strong,readonly) NSMutableSet<NSString *> *protocols;
@property(nonatomic,strong,readonly) NSMutableArray<NSString *> *warnings;
@property(nonatomic,copy,nullable) BOOL (^shouldContinue)(void);
- (void)checkpoint;
- (HDType *)decode:(nullable const char *)encoding;
- (NSArray<HDType *> *)decodeMethod:(nullable const char *)encoding;
- (void)warn:(NSString *)message;
- (NSString *)structureHeader;
@end
BOOL HDIdentifier(NSString *name);
// Plain declaration names exclude language keywords and Clang/preamble macros.
// Selectors accept only Clang's allowed keyword tokens and no such macros.
BOOL HDDeclarationIdentifier(NSString *name);
// Also reject typedef names from the objc/objc.h + NSZone preamble in class
// positions, without rejecting typedef spellings in other identifier scopes.
BOOL HDClassIdentifier(NSString *name);
BOOL HDSelectorIdentifier(NSString *name);
NSString *HDComment(NSString *text);
NSString *_Nullable HDDemangle(NSString *name);
NS_ASSUME_NONNULL_END
