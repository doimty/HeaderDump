#undef objc_copyClassNamesForImage
#undef objc_copyClassList
#undef objc_copyProtocolList
#undef class_copyProtocolList
#undef protocol_copyProtocolList
#undef class_copyIvarList
#undef class_copyPropertyList
#undef property_copyAttributeList
#undef class_copyMethodList
#undef protocol_copyPropertyList2
#undef protocol_copyMethodDescriptionList
#undef free
#undef dladdr
#undef dlopen
#import <Foundation/Foundation.h>
#import "HDHeaderGenerator.h"
#import "HDumpRuntime.h"
#import "HDumpFiles.h"
#import <objc/runtime.h>
#include <mach-o/dyld.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

// The compile command redirects these four credential queries for this Mac fixture
// only. The production implementation still enforces real mobile credentials.
uid_t HDTestGetUID(void){return HD_MOBILE_UID;}
uid_t HDTestGetEUID(void){return HD_MOBILE_UID;}
gid_t HDTestGetGID(void){return HD_MOBILE_GID;}
gid_t HDTestGetEGID(void){return HD_MOBILE_GID;}
static NSUInteger runtimeLoadAttempts;
void *HDTestDlopen(const char *path,int mode){runtimeLoadAttempts++;return dlopen(path,mode);}
static NSArray<NSString *> *longHeaderInventory,*preambleInventory;
static const void *longHeaderCategoryMethod,*preambleCategoryMethod,*caseHeaderCategoryMethod;
static NSArray<NSString *> *caseHeaderInventory;
static unsigned inventoryPhase;
static void *inventoryAllocation;
static NSUInteger inventoryCopies,inventoryReleases;
static NSMutableSet<NSValue *> *memberAllocations;
static NSUInteger memberCopies,memberReleases;
static Protocol *skippedBudgetProtocol;
static void *skippedBudgetAllocation;
static BOOL skippedBudgetActive;
static NSUInteger skippedBudgetCopies,skippedBudgetReleases;
static void HDTrackMemberCopy(void *allocation,unsigned count,unsigned phase){
    if(inventoryPhase<4 || !allocation)return;
    [memberAllocations addObject:[NSValue valueWithPointer:allocation]];memberCopies++;
    if(inventoryPhase==phase && count && !inventoryAllocation){inventoryCopies++;inventoryAllocation=allocation;}
}
// Only count the selected real runtime copy, never replace its contents. The
// production free is observed before forwarding it to the real allocator.
void HDTestGeneratorFree(void *allocation){
    if(skippedBudgetActive && allocation==skippedBudgetAllocation){skippedBudgetActive=NO;skippedBudgetReleases++;}
    if(inventoryPhase && allocation && allocation==inventoryAllocation)inventoryReleases++;
    NSValue *pointer=allocation && memberAllocations?[NSValue valueWithPointer:allocation]:nil;
    if(pointer && [memberAllocations containsObject:pointer]){[memberAllocations removeObject:pointer];memberReleases++;}
    free(allocation);
}
Class __unsafe_unretained *HDTestCopyClassList(unsigned int *count){
    Class __unsafe_unretained *classes=objc_copyClassList(count);
    if(inventoryPhase==2){inventoryCopies++;inventoryAllocation=(void *)classes;}
    return classes;
}
Protocol *__unsafe_unretained *HDTestCopyProtocolList(unsigned int *count){
    Protocol *__unsafe_unretained *protocols=objc_copyProtocolList(count);
    if(inventoryPhase==3){inventoryCopies++;inventoryAllocation=(void *)protocols;}
    return protocols;
}
Protocol *__unsafe_unretained *HDTestClassCopyProtocolList(Class __unsafe_unretained cls,unsigned int *count){
    Protocol *__unsafe_unretained *result=class_copyProtocolList(cls,count);HDTrackMemberCopy(result,*count,4);return result;
}
Protocol *__unsafe_unretained *HDTestProtocolCopyProtocolList(Protocol *protocol,unsigned int *count){
    Protocol *__unsafe_unretained *result=protocol_copyProtocolList(protocol,count);HDTrackMemberCopy(result,*count,5);return result;
}
Ivar *HDTestClassCopyIvarList(Class __unsafe_unretained cls,unsigned int *count){
    Ivar *result=class_copyIvarList(cls,count);HDTrackMemberCopy(result,*count,6);return result;
}
objc_property_t *HDTestClassCopyPropertyList(Class __unsafe_unretained cls,unsigned int *count){
    objc_property_t *result=class_copyPropertyList(cls,count);HDTrackMemberCopy(result,*count,7);return result;
}
objc_property_attribute_t *HDTestPropertyCopyAttributeList(objc_property_t property,unsigned int *count){
    objc_property_attribute_t *result=property_copyAttributeList(property,count);HDTrackMemberCopy(result,*count,8);return result;
}
Method *HDTestClassCopyMethodList(Class __unsafe_unretained cls,unsigned int *count){
    Method *result=class_copyMethodList(cls,count);HDTrackMemberCopy(result,*count,9);return result;
}
objc_property_t *HDTestProtocolCopyPropertyList2(Protocol *protocol,unsigned int *count,BOOL required,BOOL instance){
    objc_property_t *result=protocol_copyPropertyList2(protocol,count,required,instance);HDTrackMemberCopy(result,*count,10);return result;
}
struct objc_method_description *HDTestProtocolCopyMethodDescriptionList(Protocol *protocol,BOOL required,BOOL instance,unsigned int *count){
    struct objc_method_description *result=protocol_copyMethodDescriptionList(protocol,required,instance,count);HDTrackMemberCopy(result,*count,11);
    // Observe the real copied duplicate table without changing its metadata.
    // The controlled budget is active only until production frees this table.
    if(protocol==skippedBudgetProtocol && required && instance && result && *count==128){
        skippedBudgetAllocation=result;skippedBudgetActive=YES;skippedBudgetCopies++;
    }
    return result;
}
// Filter only the image inventory for focused SDK and long-name fixtures. The
// production generator still reads real class/method/property/protocol metadata;
// its normal executable inventory remains unchanged.
const char **HDTestCopyClassNamesForImage(const char *image,unsigned int *count) {
    if(strcmp(image,"/fixture/LongHeaders")==0 || strcmp(image,"/fixture/PreambleNames")==0 || strcmp(image,"/fixture/CaseHeaders")==0){
        NSArray<NSString *> *inventory=strcmp(image,"/fixture/LongHeaders")==0?longHeaderInventory:strcmp(image,"/fixture/PreambleNames")==0?preambleInventory:caseHeaderInventory;
        const char **names=calloc(inventory.count+1,sizeof(char *));
        if(!names){*count=0;return NULL;}
        for(NSUInteger i=0;i<inventory.count;i++)names[i]=inventory[i].UTF8String;
        *count=(unsigned)inventory.count;return names;
    }
    const char *name=NULL;
    if(strcmp(image,"/fixture/FoundationString")==0)name="NSString";
    if(strcmp(image,"/fixture/FoundationProxy")==0)name="NSProxy";
    if(!name){
        const char **names=objc_copyClassNamesForImage(image,count);
        if(inventoryPhase==1){inventoryCopies++;inventoryAllocation=(void *)names;}
        return names;
    }
    const char **names=calloc(2,sizeof(char *));
    if(!names){*count=0;return NULL;}
    names[0]=class_getName(objc_getClass(name));*count=1;return names;
}
// Mac fixture paths have no RootHide translation or mobile account ownership.
// These filesystem boundaries and the focused inventory above are substituted;
// metadata decoding and all emitted declarations use the production code.
NSError *HDError(NSInteger code,NSString *message){return [NSError errorWithDomain:@"HeaderDump" code:code userInfo:@{NSLocalizedDescriptionKey:message}];}
NSString *HDSafeName(NSString *name){return name;}
NSString *HDHostPath(NSString *path){return path;}
NSString *HDRealPath(NSString *path){char *resolved=realpath(path.fileSystemRepresentation,NULL);NSString *result=resolved?@(resolved):path;free(resolved);return result;}
static NSString *writeFailureLeaf;
BOOL HDPrepareOutputDirectory(NSString *path,NSError **error){
    if(![NSFileManager.defaultManager createDirectoryAtPath:path withIntermediateDirectories:NO attributes:nil error:error])return NO;
    NSArray *entries=[NSFileManager.defaultManager contentsOfDirectoryAtPath:path error:error];
    if(!entries || entries.count)return NO;
    // Inject an output collision after the normal empty-directory check. Header
    // emission and its error handling still run through the production code.
    return !writeFailureLeaf || [NSFileManager.defaultManager createDirectoryAtPath:[path stringByAppendingPathComponent:writeFailureLeaf] withIntermediateDirectories:NO attributes:nil error:error];
}

typedef struct HDGeneratorPoint { double x; double y; } HDGeneratorPoint;
typedef struct HDGeneratorAligned { char prefix; unsigned : 0; int value; } HDGeneratorAligned;
typedef struct HDGeneratorObjectStorage { id __unsafe_unretained *items; } HDGeneratorObjectStorage;
typedef struct HDGeneratorObjectFields {
    id __unsafe_unretained object;
    int count;
    id __unsafe_unretained second;
    NSString * __unsafe_unretained named;
    id<NSCopying> __unsafe_unretained qualified;
    id __unsafe_unretained *storage;
    _Atomic(id) atomicObject;
    NSObject * __unsafe_unretained last;
} HDGeneratorObjectFields;
typedef struct HDGeneratorUnionPayload { id __unsafe_unretained value; } HDGeneratorUnionPayload;
typedef union HDGeneratorObjectUnion {
    NSObject * __unsafe_unretained named;
    id __unsafe_unretained objects[2];
    HDGeneratorUnionPayload payload;
    id __unsafe_unretained object;
    NSInteger integer;
} HDGeneratorObjectUnion;
@protocol HDGeneratorParent
- (NSInteger)requiredValue;
@end
@protocol HDGeneratorChild <HDGeneratorParent>
@property(nonatomic,readonly) NSString *protocolTitle;
@optional
@property(nonatomic) NSInteger optionalCount;
- (void)optionalAction:(id)sender;
@end
@interface HDGeneratorBase : NSObject
@end
@implementation HDGeneratorBase
@end
// Never message this class. Merely discovering and exporting its metadata must
// not send retain/class/description or cause its application-defined initializer.
static NSUInteger metadataInitializations,metadataRetains;
// Install through the runtime below: ARC source cannot implement +retain. The
// raw C signature deliberately avoids ARC retaining its immortal Class argument.
static void *HDMetadataRetain(void *object,SEL selector){(void)selector;metadataRetains++;return object;}
@interface HDGeneratorUninitialized : NSObject
- (int)uninitializedValue;
@end
@implementation HDGeneratorUninitialized
+ (void)initialize { metadataInitializations++; }
- (int)uninitializedValue { return 1; }
@end
// These legal ObjC class names deliberately match the generated C tags for
// HDGeneratorPoint and HDGeneratorObjectUnion. Never rename or omit either type.
@interface HD_HDGeneratorPoint : NSObject
@end
@implementation HD_HDGeneratorPoint
@end
@interface HDUnion_HDGeneratorObjectUnion : NSObject
@end
@implementation HDUnion_HDGeneratorObjectUnion
@end
@class HDGeneratorDescendant,HDGeneratorUnknownResult;
@interface HDGeneratorFixture : HDGeneratorBase <HDGeneratorChild, NSCopying> {
    HDGeneratorPoint _point;
    HDGeneratorAligned _aligned;
    unsigned _flags : 3;
    int _values[3];
    void (*_callback)(NSInteger);
    __int128 _wideInteger;
    const int (*_constantValues)[3];
    _Atomic(int) _atomicCount;
    _Atomic(int *) _atomicPointer;
    _Atomic(id) _atomicObject;
    int _Complex _complexCount;
    id __unsafe_unretained *_objectStorage;
    NSObject * __unsafe_unretained *_namedObjectStorage;
    id __unsafe_unretained (*_objectRows)[3];
    HDGeneratorObjectStorage _storage;
    HDGeneratorObjectFields _objectFields;
    HDGeneratorObjectUnion _objectUnion;
}
@property(nonatomic,copy,getter=displayTitle,setter=renameTitle:) NSString *title;
@property(nonatomic,weak) NSObject *delegate;
@property(nonatomic,readonly) HD_HDGeneratorPoint *pointObject;
@property(nonatomic,readonly) HDUnion_HDGeneratorObjectUnion *unionObject;
@property(class,nonatomic,readonly) NSInteger totalCount;
@property(nonatomic,assign) id __unsafe_unretained *objectStorage;
@property(nonatomic,readonly,getter=return) NSInteger keywordValue;
@property(class,nonatomic,readonly) NSInteger keywordValue;
@property(nonatomic,readonly) Class initDynamicClass;
@property(nonatomic,readonly,getter=__initDynamicClass) Class dynamicClass;
@property(nonatomic,readonly) NSString *initDynamicText;
@property(nonatomic,readonly,getter=__initDynamicText) NSString *dynamicText;
@property(nonatomic,readonly) NSString *initImplementedText;
@property(nonatomic,readonly) Class initInvalidClass;
@property(nonatomic,readonly,getter=__initInvalidText) NSString *invalidText;
@property(nonatomic,readonly) NSString<NSCopying> *initQualifiedText;
@property(nonatomic,readonly) HDGeneratorUninitialized *initUninitialized;
@property(nonatomic,readonly) HDGeneratorUnknownResult *initUnknownResult;
@property(nonatomic,readonly) HDGeneratorBase *initBase;
@property(nonatomic,readonly) HDGeneratorFixture *initPeer;
@property(nonatomic,readonly) HDGeneratorDescendant *initDescendant;
@property(nonatomic,readonly) id initDynamicAny;
@property(nonatomic,readonly) NSString *initializeText;
@property(class,nonatomic,readonly) NSString *initClassText;
- (Class)initDynamicClass __attribute__((objc_method_family(none)));
- (Class)__initDynamicClass __attribute__((objc_method_family(none)));
- (NSString *)initDynamicText __attribute__((objc_method_family(none)));
- (NSString *)__initDynamicText __attribute__((objc_method_family(none)));
- (NSString *)initImplementedText __attribute__((objc_method_family(none)));
- (Class)initInvalidClass __attribute__((objc_method_family(none)));
- (NSString *)__initInvalidText __attribute__((objc_method_family(none)));
- (NSString<NSCopying> *)initQualifiedText __attribute__((objc_method_family(none)));
- (HDGeneratorUninitialized *)initUninitialized __attribute__((objc_method_family(none)));
- (HDGeneratorPoint)move:(HDGeneratorPoint)point context:(void *)context;
- (void)setCallback:(void (*)(NSInteger))callback;
- (NSInteger)combine:(NSInteger)first :(NSInteger)second;
- (void)int:(NSInteger)value;
- (unsigned __int128)wideValue:(__int128)value;
- (void)readObject:(id __autoreleasing *)object;
- (void)consumeObjects:(id __unsafe_unretained [3])objects;
- (HDGeneratorObjectUnion)unionValue:(HDGeneratorObjectUnion)value;
- (Class)initClass:(NSInteger)value __attribute__((objc_method_family(none)));
- (Class)__initClass __attribute__((objc_method_family(none)));
- (Class)initializeFixture;
+ (Class)initClass;
+ (void)perform:(void (^)(void))completion;
@end
@implementation HDGeneratorFixture
@dynamic pointObject, unionObject, initDynamicClass, dynamicClass, initDynamicText, dynamicText, initInvalidClass, invalidText, initQualifiedText, initUninitialized, initUnknownResult, initBase, initPeer, initDescendant, initDynamicAny, initializeText;
- (NSString *)initImplementedText{return @"fixture";}
+ (NSString *)initClassText{return @"fixture";}
- (NSString *)protocolTitle{return self.title;}
- (NSInteger)requiredValue{return 7;}
- (NSInteger)return{return 3;}
- (void)int:(NSInteger)value{(void)value;}
- (id)copyWithZone:(NSZone *)zone{(void)zone;return self;}
+ (NSInteger)totalCount{return 1;}
+ (NSInteger)keywordValue{return 2;}
- (HDGeneratorPoint)move:(HDGeneratorPoint)point context:(void *)context{(void)context;return point;}
- (void)setCallback:(void (*)(NSInteger))callback{_callback=callback;}
- (NSInteger)combine:(NSInteger)first :(NSInteger)second{return first+second;}
- (unsigned __int128)wideValue:(__int128)value{return (unsigned __int128)value;}
- (void)readObject:(id __autoreleasing *)object{(void)object;}
- (void)consumeObjects:(id __unsafe_unretained [3])objects{(void)objects;}
- (HDGeneratorObjectUnion)unionValue:(HDGeneratorObjectUnion)value{return value;}
- (Class)initClass:(NSInteger)value{(void)value;return NSObject.class;}
- (Class)__initClass{return NSObject.class;}
- (Class)initializeFixture{return NSObject.class;}
+ (Class)initClass{return NSObject.class;}
+ (void)perform:(void (^)(void))completion{if(completion)completion();}
@end
@interface HDGeneratorDescendant : HDGeneratorFixture
@end
@implementation HDGeneratorDescendant
@end
@interface HDGeneratorFixture (HeaderDumpPropertyRedeclaration)
@property(nonatomic,copy,getter=displayTitle,setter=renameTitle:) NSString *title;
@property(class,nonatomic,readonly) NSInteger totalCount;
@end
@implementation HDGeneratorFixture (HeaderDumpPropertyRedeclaration)
@dynamic title, totalCount;
@end
@interface HDGeneratorFixture (HeaderDumpGetterFixture)
@property(nonatomic,readonly) Class initCategoryClass;
@property(nonatomic,readonly,getter=__initCategoryClass) Class categoryClass;
- (Class)initCategoryClass __attribute__((objc_method_family(none)));
- (Class)__initCategoryClass __attribute__((objc_method_family(none)));
+ (Class)initCategoryClass;
- (NSInteger)hd_categoryOnlyMethod;
@end
@implementation HDGeneratorFixture (HeaderDumpGetterFixture)
- (Class)initCategoryClass{return NSObject.class;}
- (Class)__initCategoryClass{return NSString.class;}
+ (Class)initCategoryClass{return NSProxy.class;}
- (NSInteger)hd_categoryOnlyMethod{return 3;}
@end
@interface NSObject (HeaderDumpFixture)
- (void)hd_fixtureExtra;
@end
@implementation NSObject (HeaderDumpFixture)
- (void)hd_fixtureExtra{}
@end

static const void *categoryDefaultGetter,*categoryCustomGetter,*categoryClassMethod,*categoryOtherMethod;
static NSUInteger recoveredGetterSymbols;
int HDTestDladdr(const void *address,Dl_info *info) {
    int result=dladdr(address,info);
    if(!result)return result;
    // Dynamic classes have no on-disk image. Attribute only the dedicated C
    // IMP to the synthetic image; method tables and declarations remain real.
    if(address==longHeaderCategoryMethod)info->dli_fname="/fixture/LongHeaders";
    if(address==preambleCategoryMethod)info->dli_fname="/fixture/PreambleNames";
    if(address==caseHeaderCategoryMethod)info->dli_fname="/fixture/CaseHeaders";
    // Only symbol attribution is fixed here: all four IMPs and their metadata
    // come from the real category above. Do not depend on local-symbol export
    // choices of the Mac linker to exercise category recovery deterministically.
    if(address==categoryDefaultGetter){info->dli_sname="-[HDGeneratorFixture(HeaderDumpGetterFixture) initCategoryClass]";recoveredGetterSymbols++;}
    else if(address==categoryCustomGetter){info->dli_sname="-[HDGeneratorFixture(HeaderDumpGetterFixture) __initCategoryClass]";recoveredGetterSymbols++;}
    else if(address==categoryClassMethod)info->dli_sname="+[HDGeneratorFixture(HeaderDumpGetterFixture) initCategoryClass]";
    else if(address==categoryOtherMethod)info->dli_sname="-[HDGeneratorFixture(HeaderDumpGetterFixture) hd_categoryOnlyMethod]";
    return result;
}

static NSUInteger failures;
static void Check(BOOL ok,NSString *message){if(!ok){fprintf(stderr,"FAIL %s\n",message.UTF8String);failures++;}}
static NSUInteger PropertyCount(NSString *header,NSString *name) {
    NSUInteger count=0;NSString *declarator=[NSString stringWithFormat:@" %@;",name];
    for(NSString *line in [header componentsSeparatedByString:@"\n"])
        if([line hasPrefix:@"@property"] && [line containsString:declarator])count++;
    return count;
}
static void HDInvalidReturn(id object,SEL selector){(void)object;(void)selector;}
static void HDInvalidArgument(id object,SEL selector,void *value){(void)object;(void)selector;(void)value;}
static void HDLongCategory(id object,SEL selector){(void)object;(void)selector;}
static void HDCaseCategory(id object,SEL selector){(void)object;(void)selector;}
static int HDPreambleValue(void *object,SEL selector){(void)object;(void)selector;return 1;}
static void CheckPreambleClassNames(NSString *root){
    NSArray<NSString *> *contextMacros=@[@"__LINE__",@"__FILE__",@"__DATE__",@"__TIME__",@"__COUNTER__",@"__FLT_EVAL_METHOD__",@"__BASE_FILE__",@"__INCLUDE_LEVEL__",@"__TIMESTAMP__",@"__FILE_NAME__",@"__MODULE__"];
    NSArray<NSString *> *names=[@[@"id",@"Class",@"SEL",@"IMP",@"BOOL",@"objc_objectptr_t",@"NSZone"] arrayByAddingObjectsFromArray:contextMacros];
    for(NSString *name in names){
        Class __unsafe_unretained cls=objc_lookUpClass(name.UTF8String);
        if(!cls){
            cls=objc_allocateClassPair(objc_lookUpClass("NSObject"),name.UTF8String,0);
            Check(cls!=Nil,@"Allocate real metadata with a class name that conflicts with a generated preamble typedef");if(!cls)return;
            Check(class_addMethod(cls,sel_registerName("hd_preambleValue"),(IMP)HDPreambleValue,"i@:"),@"Register category-attributable metadata on the conflicting class without messaging it");
            objc_registerClassPair(cls);
        }
    }
    Class __unsafe_unretained child=objc_allocateClassPair(objc_lookUpClass("BOOL"),"HDGeneratorPreambleChild",0);
    Check(child!=Nil,@"Allocate a child whose real superclass name conflicts with BOOL");if(!child)return;
    Check(class_addMethod(child,sel_registerName("hd_childPreambleValue"),(IMP)HDPreambleValue,"i@:"),@"Register ordinary child metadata beneath a conflicting superclass");
    NSArray<NSString *> *macros=[@[@"bool",@"true",@"false",@"YES",@"NO",@"nil",@"Nil",@"__strong",@"__weak",@"__autoreleasing",@"__unsafe_unretained",@"__nonnull",@"__nullable",@"__null_unspecified"] arrayByAddingObjectsFromArray:contextMacros];
    objc_property_attribute_t scalarProperty[]={{"T","i"},{"N",""}};
    for(NSString *name in macros){
        Check(class_addIvar(child,name.UTF8String,sizeof(int),2,"i"),@"Register a real ivar whose unsuffixed spelling would expand as a preamble macro");
        Check(class_addProperty(child,name.UTF8String,scalarProperty,2),@"Register macro-spelled property metadata without invoking its accessors");
        Check(class_addMethod(child,sel_registerName(name.UTF8String),(IMP)HDPreambleValue,"i@:"),@"Register a macro-spelled unary method");
        Check(class_addMethod(child,sel_registerName([@"hd_macro:" stringByAppendingFormat:@"%@:",name].UTF8String),(IMP)HDInvalidArgument,"v@:ii"),@"Register a macro-spelled second selector keyword");
    }
    objc_property_attribute_t macroAccessors[]={{"T","i"},{"N",""},{"G","YES"},{"S","NO:"}};
    Check(class_addProperty(child,"hd_macroAccessors",macroAccessors,4),@"Register macro getter/setter metadata for default-accessor recovery");
    objc_property_attribute_t ownershipAccessors[]={{"T","i"},{"N",""},{"G","__strong"},{"S","__weak:"}};
    Check(class_addProperty(child,"hd_ownershipAccessors",ownershipAccessors,4),@"Register ownership-macro accessors without invoking them");
    objc_property_attribute_t contextAccessors[]={{"T","i"},{"N",""},{"G","__LINE__"},{"S","__COUNTER__:"}};
    Check(class_addProperty(child,"hd_contextAccessors",contextAccessors,4),@"Register context-macro accessors as literal metadata without expanding or invoking them");
    Check(class_addIvar(child,"BOOL",sizeof(int),2,"i") && class_addProperty(child,"SEL",scalarProperty,2) && class_addMethod(child,sel_registerName("NSZone"),(IMP)HDPreambleValue,"i@:"),@"Typedef spellings remain legal ivar/property/selector identifiers");
    objc_registerClassPair(child);
    preambleCategoryMethod=(const void *)(IMP)HDPreambleValue;
    preambleInventory=[names arrayByAddingObject:@"HDGeneratorPreambleChild"];
    NSString *directory=[root stringByAppendingString:@"-PreambleNames"];NSError *error=nil;
    NSDictionary *summary=HDGenerateHeaders(@"/fixture/PreambleNames",directory,&error);
    Check(summary!=nil,error.localizedDescription?:@"Generate real preamble-conflicting metadata with declarable fallbacks");if(!summary)return;
    NSArray *files=summary[@"files"],*skipped=summary[@"skippedSwiftOrInvalid"];
    Check([summary[@"classes"] unsignedIntegerValue]==1 && files.count==2,@"Conflicting class and external-category headers are omitted while the child and shared types survive");
    for(NSString *name in names)Check([skipped containsObject:name],@"The skipped-class manifest retains every conflicting runtime name");
    NSString *header=[NSString stringWithContentsOfFile:[directory stringByAppendingPathComponent:@"HDGeneratorPreambleChild.h"] encoding:NSUTF8StringEncoding error:nil];
    Check([header containsString:@"@interface HDGeneratorPreambleChild\n"] && [header containsString:@"- (int)hd_childPreambleValue;"] && [header containsString:@"// Superclass BOOL cannot be declared as a class in this header."],@"A conflicting superclass is documented instead of becoming an invalid inheritance clause");
    NSString *warnings=[summary[@"warnings"] componentsJoinedByString:@"\n"];
    for(NSString *macro in macros){
        Check(![header containsString:[NSString stringWithFormat:@"    int %@;",macro]] && PropertyCount(header,macro)==0 && ![header containsString:[NSString stringWithFormat:@"- (int)%@;",macro]] && ![header containsString:[NSString stringWithFormat:@" %@:(int)",macro]],@"Unsuffixed macro tokens cannot escape into ivars, properties or any selector keyword");
        Check([warnings containsString:[NSString stringWithFormat:@"Ivar name '%@'",macro]] && [warnings containsString:[NSString stringWithFormat:@"Property name '%@'",macro]] && [warnings containsString:[NSString stringWithFormat:@"Method selector '%@'",macro]],@"Every omitted macro member retains its original name and reason in warnings");
    }
    Check([header containsString:@"@property (nonatomic, readwrite, assign) int hd_macroAccessors;"] && ![header containsString:@"getter=YES"] && ![header containsString:@"setter=NO:"] && [warnings containsString:@"Property hd_macroAccessors has an invalid getter"] && [warnings containsString:@"Property hd_macroAccessors has an invalid setter"],@"Macro accessor attributes fall back to the ordinary property accessors with a diagnostic");
    Check([header containsString:@"@property (nonatomic, readwrite, assign) int hd_ownershipAccessors;"] && ![header containsString:@"getter=__strong"] && ![header containsString:@"setter=__weak:"] && [warnings containsString:@"Property hd_ownershipAccessors has an invalid getter"] && [warnings containsString:@"Property hd_ownershipAccessors has an invalid setter"],@"Compiler ownership macros cannot expand inside generated custom accessor attributes");
    Check([header containsString:@"@property (nonatomic, readwrite, assign) int hd_contextAccessors;"] && ![header containsString:@"getter=__LINE__"] && ![header containsString:@"setter=__COUNTER__:"] && [warnings containsString:@"Property hd_contextAccessors has an invalid getter"] && [warnings containsString:@"Property hd_contextAccessors has an invalid setter"],@"Compiler context macros cannot expand inside generated custom accessor attributes");
    Check([header containsString:@"    int BOOL;"] && PropertyCount(header,@"SEL")==1 && [header containsString:@"- (int)NSZone;"],@"Class-only typedef restrictions never erase legal member/selector spellings");
    Check([[summary[@"warnings"] componentsJoinedByString:@"\n"] containsString:@"conflicts with a generated preamble name"],@"Skipped preamble class names carry a concrete warning");
}
static void CheckLongHeaderNames(NSString *root) {
    NSString *stem=[@"HDGeneratorLongHeader" stringByPaddingToLength:280 withString:@"X" startingAtIndex:0];
    NSString *parent=[stem stringByAppendingString:@"Parent"],*peer=[stem stringByAppendingString:@"Peer"];
    NSString *boundary=[@"HDGeneratorBoundary" stringByPaddingToLength:253 withString:@"Y" startingAtIndex:0];
    NSString *child=@"HDGeneratorLongHeaderChild";
    NSArray<NSString *> *names=@[parent,peer,boundary,child];
    for(NSString *name in names){
        Class __unsafe_unretained superclass=[name isEqualToString:child]?objc_lookUpClass(parent.UTF8String):objc_lookUpClass("NSObject");
        Class __unsafe_unretained cls=objc_allocateClassPair(superclass,name.UTF8String,0);
        Check(cls!=Nil,@"Allocate real classes with long and boundary declaration names");if(!cls)return;
        objc_registerClassPair(cls);
    }
    NSString *parentProtocol=[stem stringByAppendingString:@"ParentProtocol"],*childProtocol=[stem stringByAppendingString:@"ChildProtocol"];
    NSString *boundaryProtocol=[@"HDGeneratorProtocolBoundary" stringByPaddingToLength:244 withString:@"Z" startingAtIndex:0];
    Protocol *ancestor=nil;
    for(NSString *name in @[parentProtocol,childProtocol,boundaryProtocol]){
        Protocol *protocol=objc_allocateProtocol(name.UTF8String);
        Check(protocol!=nil,@"Allocate real long-name protocols");if(!protocol)return;
        if([name isEqualToString:childProtocol])protocol_addProtocol(protocol,ancestor);
        objc_registerProtocol(protocol);
        if([name isEqualToString:parentProtocol])ancestor=protocol;
        else Check(class_addProtocol(objc_lookUpClass(child.UTF8String),protocol),@"Adopt long and boundary protocol metadata");
    }
    NSString *external=[stem stringByAppendingString:@"External"];
    NSString *categoryBoundary=[@"HDGeneratorCategoryBoundary" stringByPaddingToLength:242 withString:@"Q" startingAtIndex:0];
    for(NSString *name in @[external,categoryBoundary]){
        Class __unsafe_unretained cls=objc_allocateClassPair(objc_lookUpClass("NSObject"),name.UTF8String,0);
        Check(cls!=Nil,@"Allocate external owners for long and boundary category filenames");if(!cls)return;
        if(!class_addMethod(cls,sel_registerName("hd_longCategory"),(IMP)HDLongCategory,"v@:")){
            Check(NO,@"Register a real external category method");return;
        }
        objc_registerClassPair(cls);
    }
    longHeaderCategoryMethod=(const void *)(IMP)HDLongCategory;longHeaderInventory=names;
    NSString *directory=[root stringByAppendingString:@"-LongHeaders"];
    NSError *error=nil;NSDictionary *summary=HDGenerateHeaders(@"/fixture/LongHeaders",directory,&error);
    Check(summary!=nil,error.localizedDescription?:@"Generate real long-name metadata without a filename error");if(!summary)return;
    NSArray<NSString *> *files=summary[@"files"];
    Check(files.count==10 && [NSSet setWithArray:files].count==files.count,@"Long-name classes, protocols, categories and structs each retain a unique manifest entry");
    Check([files containsObject:[boundary stringByAppendingString:@".h"]] && [files containsObject:[boundaryProtocol stringByAppendingString:@"-Protocol.h"]] && [files containsObject:[categoryBoundary stringByAppendingString:@"+Categories.h"]],@"Exactly 255-byte class, protocol and category filenames retain their original spelling");
    NSMutableDictionary<NSString *,NSString *> *declarations=[NSMutableDictionary dictionary];
    for(NSString *file in files){
        Check([file lengthOfBytesUsingEncoding:NSUTF8StringEncoding]<=255,@"Every manifest leaf fits the filesystem byte limit");
        NSString *body=[NSString stringWithContentsOfFile:[directory stringByAppendingPathComponent:file] encoding:NSUTF8StringEncoding error:nil];
        Check(body.length>0,@"Every shortened manifest file exists with content");
        for(NSString *name in names)
            if([body containsString:[NSString stringWithFormat:@"\n@interface %@ : ",name]])declarations[name]=file;
        for(NSString *name in @[parentProtocol,childProtocol])
            if([body containsString:[NSString stringWithFormat:@"\n@protocol %@\n",name]] || [body containsString:[NSString stringWithFormat:@"\n@protocol %@ <",name]])declarations[name]=file;
        if([body containsString:[NSString stringWithFormat:@"\n@interface %@ (HeaderDumpRecovered)\n",external]])declarations[external]=file;
        for(NSString *line in [body componentsSeparatedByString:@"\n"]){
            if([line hasPrefix:@"#import \""] && [line hasSuffix:@"\""]){
                NSString *dependency=[line substringWithRange:NSMakeRange(9,line.length-10)];
                Check([files containsObject:dependency] && [NSData dataWithContentsOfFile:[directory stringByAppendingPathComponent:dependency]].length>0,@"Every superclass/protocol/shared-type import resolves to its emitted filename");
            }
        }
    }
    for(NSString *name in @[parent,peer,parentProtocol,childProtocol,external]){
        NSString *file=declarations[name];
        Check(file.length==227 && [file hasPrefix:[[stem substringToIndex:160] stringByAppendingString:@"-"]],@"Shortened leaves retain a readable prefix and full-name digest without changing declaration identifiers");
    }
    Check(declarations[parent]!=nil && declarations[peer]!=nil && ![declarations[parent] isEqualToString:declarations[peer]],@"Names that differ after a shared 160-byte prefix cannot overwrite each other");
    NSDictionary *repeated=HDGenerateHeaders(@"/fixture/LongHeaders",[directory stringByAppendingString:@"Repeat"],&error);
    Check(repeated!=nil && [repeated[@"files"] isEqual:files],@"Repeated exports produce identical long-name mappings");
}
static void CheckCaseHeaderNames(NSString *root){
    NSString *parent=@"HDGeneratorCaseParent",*upperParent=parent.uppercaseString;
    NSArray<NSString *> *parents=@[parent,upperParent],*children=@[@"HDGeneratorCaseMixedChild",@"HDGeneratorCaseUpperChild"];
    for(NSUInteger i=0;i<parents.count;i++){
        Class __unsafe_unretained cls=objc_allocateClassPair(objc_lookUpClass("NSObject"),parents[i].UTF8String,0);
        Check(cls!=Nil,@"Allocate a real class pair differing only by case");if(!cls)return;
        objc_registerClassPair(cls);
        Class __unsafe_unretained child=objc_allocateClassPair(cls,children[i].UTF8String,0);
        Check(child!=Nil,@"Allocate a child for each case-sensitive superclass identity");if(!child)return;
        objc_registerClassPair(child);
    }
    NSString *protocolName=@"HDGeneratorCaseProtocol",*upperProtocol=protocolName.uppercaseString;
    Protocol *protocols[2]={nil,nil};
    for(NSUInteger i=0;i<2;i++){
        NSString *name=i?upperProtocol:protocolName;
        protocols[i]=objc_allocateProtocol(name.UTF8String);
        Check(protocols[i]!=nil,@"Allocate a real case-sensitive protocol pair");if(!protocols[i])return;
        objc_registerProtocol(protocols[i]);
    }
    Protocol *adopter=objc_allocateProtocol("HDGeneratorCaseAdopter");
    Check(adopter!=nil,@"Allocate a protocol adopting both case-sensitive parents");if(!adopter)return;
    protocol_addProtocol(adopter,protocols[0]);protocol_addProtocol(adopter,protocols[1]);objc_registerProtocol(adopter);
    for(NSString *name in children)Check(class_addProtocol(objc_lookUpClass(name.UTF8String),adopter),@"Adopt the protocol pair through actual runtime metadata");
    NSString *external=@"HDGeneratorCaseExternal",*upperExternal=external.uppercaseString;
    for(NSString *name in @[external,upperExternal]){
        Class __unsafe_unretained cls=objc_allocateClassPair(objc_lookUpClass("NSObject"),name.UTF8String,0);
        Check(cls!=Nil,@"Allocate a real case-sensitive external category owner");if(!cls)return;
        Check(class_addMethod(cls,sel_registerName("hd_caseCategory"),(IMP)HDCaseCategory,"v@:"),@"Register category-attributable metadata without invoking its implementation");
        objc_registerClassPair(cls);
    }
    caseHeaderInventory=[parents arrayByAddingObjectsFromArray:children];caseHeaderCategoryMethod=(const void *)(IMP)HDCaseCategory;
    NSString *directory=[root stringByAppendingString:@"-CaseHeaders"];NSError *error=nil;
    NSDictionary *summary=HDGenerateHeaders(@"/fixture/CaseHeaders",directory,&error);
    Check(summary!=nil,error.localizedDescription?:@"Generate case-sensitive metadata without filesystem aliasing");if(!summary)return;
    NSArray<NSString *> *files=summary[@"files"];NSMutableSet *folded=[NSMutableSet set];
    NSMutableDictionary<NSString *,NSString *> *declarations=[NSMutableDictionary dictionary];
    for(NSString *file in files){
        Check(![folded containsObject:file.lowercaseString],@"The complete manifest stays unique even on a filesystem that ignores case");[folded addObject:file.lowercaseString];
        Check([file lengthOfBytesUsingEncoding:NSUTF8StringEncoding]<=255,@"Case-collision aliases fit the filesystem leaf limit");
        NSString *body=[NSString stringWithContentsOfFile:[directory stringByAppendingPathComponent:file] encoding:NSUTF8StringEncoding error:nil];
        Check(body.length>0,@"Every mapped header exists independently with its own declaration");
        for(NSString *name in [parents arrayByAddingObjectsFromArray:children])
            if([body containsString:[NSString stringWithFormat:@"\n@interface %@ : ",name]])declarations[name]=file;
        for(NSString *name in @[protocolName,upperProtocol,@"HDGeneratorCaseAdopter"])
            if([body containsString:[NSString stringWithFormat:@"\n@protocol %@\n",name]] || [body containsString:[NSString stringWithFormat:@"\n@protocol %@ <",name]])declarations[name]=file;
        for(NSString *name in @[external,upperExternal])
            if([body containsString:[NSString stringWithFormat:@"\n@interface %@ (HeaderDumpRecovered)\n",name]])declarations[name]=file;
        for(NSString *line in [body componentsSeparatedByString:@"\n"]){
            if(![line hasPrefix:@"#import \""] || ![line hasSuffix:@"\""])continue;
            NSString *dependency=[line substringWithRange:NSMakeRange(9,line.length-10)];
            Check([files containsObject:dependency] && [NSData dataWithContentsOfFile:[directory stringByAppendingPathComponent:dependency]].length>0,@"Every remapped superclass/protocol/shared-type import resolves to its exact manifest leaf");
        }
    }
    Check(files.count==10 && folded.count==10 && declarations.count==9,@"Both classes, both protocols, both categories and their dependents survive in distinct files");
    NSArray *pairs=@[@[parent,upperParent],@[protocolName,upperProtocol],@[external,upperExternal]];
    for(NSArray<NSString *> *pair in pairs){
        NSString *first=declarations[pair[0]],*second=declarations[pair[1]];
        Check(first.length && second.length && ![first.lowercaseString isEqualToString:second.lowercaseString] && [first containsString:@"-"] && [second containsString:@"-"],@"Each conflicting spelling receives a distinct stable alias while retaining its declaration name");
    }
    for(NSUInteger i=0;i<children.count;i++){
        NSString *file=declarations[children[i]],*dependency=declarations[parents[i]];
        NSString *body=file?[NSString stringWithContentsOfFile:[directory stringByAppendingPathComponent:file] encoding:NSUTF8StringEncoding error:nil]:nil;
        Check([file isEqualToString:[children[i] stringByAppendingString:@".h"]] && dependency && [body containsString:[NSString stringWithFormat:@"#import \"%@\"",dependency]],@"Ordinary child filenames remain unchanged and each imports its correctly cased superclass alias");
    }
    NSString *adopterFile=declarations[@"HDGeneratorCaseAdopter"];
    NSString *adopterBody=adopterFile?[NSString stringWithContentsOfFile:[directory stringByAppendingPathComponent:adopterFile] encoding:NSUTF8StringEncoding error:nil]:nil;
    for(NSString *name in @[protocolName,upperProtocol]){
        NSString *file=declarations[name];
        Check(file && [adopterBody containsString:[NSString stringWithFormat:@"#import \"%@\"",file]],@"Protocol parent imports retain both identities after remapping");
    }
    NSString *warnings=[summary[@"warnings"] componentsJoinedByString:@"\n"];
    Check([warnings componentsSeparatedByString:@"conflicts without case sensitivity"].count==7,@"Every renamed class/protocol/category filename has one concrete diagnostic");
    NSDictionary *repeated=HDGenerateHeaders(@"/fixture/CaseHeaders",[directory stringByAppendingString:@"Repeat"],&error);
    Check(repeated!=nil && [repeated[@"files"] isEqual:files],@"Case-collision mappings are deterministic across repeated exports");
}
static void RegisterSetterMetadata(Class cls,Protocol *protocol){
    // None of these methods is called. Both public metadata APIs feed the real
    // generator so setter suppression must follow the property it actually emits.
    objc_property_attribute_t invalidName[]={{"T","@\"NSString\""},{"N",""},{"C",""},{"S","hd_omittedPropertySetter:"}};
    objc_property_attribute_t deallocGetter[]={{"T","@\"NSString\""},{"N",""},{"C",""},{"G","dealloc"},{"S","hd_omittedDeallocSetter:"}};
    objc_property_attribute_t readonly[]={{"T","@\"NSString\""},{"N",""},{"C",""},{"R",""},{"S","hd_readonlyObjectSetter:"}};
    objc_property_attribute_t recovered[]={{"T","@\"NSString\""},{"N",""},{"C",""},{"S","bad:setter:"},{"S","hd_recoveredObjectSetter:"},{"S","hd_spareObjectSetter:"}};
    objc_property_attribute_t defaultSetter[]={{"T","@\"NSString\""},{"N",""},{"C",""},{"S","bad:setter:"}};
    struct {const char *name;objc_property_attribute_t *attributes;unsigned count;} cases[]={
        {"hd-badObjectProperty",invalidName,4},{"hd_objectDealloc",deallocGetter,5},
        {"hd_readonlyObject",readonly,5},{"hd_recoveredObject",recovered,6},{"hd_defaultObject",defaultSetter,4}
    };
    for(unsigned i=0;i<sizeof(cases)/sizeof(cases[0]);i++){
        if(protocol)protocol_addProperty(protocol,cases[i].name,cases[i].attributes,cases[i].count,YES,YES);
        else Check(class_addProperty(cls,cases[i].name,cases[i].attributes,cases[i].count),@"Register object setter property edge case");
    }
    const char *selectors[]={"hd_omittedPropertySetter:","hd_omittedDeallocSetter:","hd_readonlyObjectSetter:","hd_recoveredObjectSetter:","hd_spareObjectSetter:","setHd_defaultObject:"};
    for(unsigned i=0;i<sizeof(selectors)/sizeof(selectors[0]);i++){
        SEL selector=sel_registerName(selectors[i]);
        if(protocol)protocol_addMethodDescription(protocol,selector,"v@:@",YES,YES);
        else Check(class_addMethod(cls,selector,(IMP)HDInvalidArgument,"v@:@"),@"Register erased object setter method");
    }
}
static void CheckInventoryUnwind(NSString *image,NSString *root){
    for(unsigned phase=1;phase<=3;phase++)for(unsigned exception=0;exception<2;exception++){
        inventoryPhase=phase;inventoryAllocation=NULL;inventoryCopies=inventoryReleases=0;
        NSString *directory=[root stringByAppendingFormat:@"-InventoryUnwind-%u-%u",phase,exception];
        NSError *error=nil;NSDictionary *summary=nil;BOOL caught=NO;
        @try{
            summary=HDGenerateHeadersControlled(image,directory,^BOOL{
                if(!inventoryAllocation)return YES;
                if(exception)@throw [NSException exceptionWithName:@"HDInventoryFixture" reason:@"Inventory callback exception" userInfo:nil];
                return NO;
            },&error);
        }@catch(NSException *failure){
            caught=[failure.name isEqualToString:@"HDInventoryFixture"];
        }@finally{inventoryPhase=0;}
        Check(inventoryAllocation && inventoryCopies==1 && inventoryReleases==1,@"Each copied image-class/global-class/global-protocol inventory is freed exactly once when its real scan unwinds");
        Check(!summary && (exception?(caught && !error):(!caught && error.code==124)),@"Inventory cleanup preserves deadline 124 and propagates other callback exceptions without publishing success");
        Check([NSFileManager.defaultManager contentsOfDirectoryAtPath:directory error:nil].count==0,@"An interrupted inventory scan leaves no published headers");
    }
    inventoryAllocation=NULL;
}
static void CheckMemberUnwind(NSString *image,NSString *root){
    for(unsigned phase=4;phase<=11;phase++){
        inventoryPhase=phase;inventoryAllocation=NULL;inventoryCopies=inventoryReleases=0;
        memberAllocations=[NSMutableSet set];memberCopies=memberReleases=0;
        NSString *directory=[root stringByAppendingFormat:@"-MemberUnwind-%u",phase];
        NSError *error=nil;NSDictionary *summary=nil;
        @try{summary=HDGenerateHeadersControlled(image,directory,^BOOL{return inventoryAllocation==NULL;},&error);}
        @finally{inventoryPhase=0;}
        Check(inventoryAllocation && inventoryCopies==1 && inventoryReleases==1,@"A budget ending inside each kind of nested member table releases that selected real copy exactly once");
        Check(memberCopies>0 && memberCopies==memberReleases && memberAllocations.count==0,@"Unwinding nested scans also releases enclosing class/property/protocol tables");
        Check(!summary && error.code==124 && [NSFileManager.defaultManager contentsOfDirectoryAtPath:directory error:nil].count==0,@"Nested table cleanup preserves timeout 124 and never publishes partial success");
        memberAllocations=nil;
    }
    inventoryAllocation=NULL;
}
static void CheckSkippedMemberBudget(NSString *image,NSString *root){
    for(unsigned setter=0;setter<2;setter++){
        NSString *name=setter?@"HDGeneratorSkippedSetterBudget":@"HDGeneratorDuplicateBudget";
        Protocol *protocol=objc_allocateProtocol(name.UTF8String);
        Check(protocol!=nil,@"Allocate a real protocol for an omitted-member budget boundary");if(!protocol)continue;
        const char *selector=setter?"setHd_skippedBudgetObject:":"hd_duplicateBudget";
        if(setter){
            objc_property_attribute_t attributes[]={{"T","@\"NSString\""},{"N",""},{"C",""}};
            protocol_addProperty(protocol,"hd_skippedBudgetObject",attributes,3,YES,YES);
        }
        for(unsigned i=0;i<128;i++)protocol_addMethodDescription(protocol,sel_registerName(selector),setter?"v@:@":"i@:",YES,YES);
        objc_registerProtocol(protocol);
        unsigned count=0;struct objc_method_description *methods=protocol_copyMethodDescriptionList(protocol,YES,YES,&count);
        BOOL realDuplicates=methods && count==128;
        for(unsigned i=0;methods && i<count;i++)if(methods[i].name!=sel_registerName(selector))realDuplicates=NO;
        free(methods);
        Check(realDuplicates,@"The runtime preserves all 128 actual duplicate method descriptions");
        Check(!setter || protocol_getProperty(protocol,"hd_skippedBudgetObject",YES,YES)!=NULL,@"The setter scenario has actual accepted object property metadata");
        Check(class_addProtocol(HDGeneratorBase.class,protocol),@"Adopt the real budget protocol without invoking a target method");
        skippedBudgetProtocol=protocol;skippedBudgetAllocation=NULL;skippedBudgetActive=NO;
        skippedBudgetCopies=skippedBudgetReleases=0;
        __block NSUInteger checks=0;NSError *error=nil;NSDictionary *summary=nil;
        NSString *directory=[root stringByAppendingFormat:@"-SkippedMemberBudget-%u",setter];
        @try{summary=HDGenerateHeadersControlled(image,directory,^BOOL{
            return !skippedBudgetActive || ++checks<32;
        },&error);}
        @finally{skippedBudgetProtocol=nil;}
        Check(!summary && error.code==124 && checks==32,@"A budget ending during omitted protocol methods fails before leaving their table, rather than succeeding after an unchecked duplicate scan");
        Check(skippedBudgetCopies==1 && skippedBudgetReleases==1 && !skippedBudgetActive,@"The interrupted real duplicate/accessor table is copied and freed exactly once");
        Check([NSFileManager.defaultManager contentsOfDirectoryAtPath:directory error:nil].count==0,@"A timeout while skipping method declarations publishes no headers or successful manifest");
        skippedBudgetAllocation=NULL;skippedBudgetActive=NO;
    }
}
int main(int argc,const char *argv[]){
    @autoreleasepool {
        if(argc!=2)return 64;
        NSString *root=@(argv[1]);NSError *error=nil;
        // Keep class/protocol metadata live before asking for the executable's image.
        Check([HDGeneratorFixture totalCount]==1 && @protocol(HDGeneratorChild)!=nil,@"Register fixture metadata");
        Class __unsafe_unretained metadataClass=objc_lookUpClass("HDGeneratorUninitialized");
        Check(metadataClass && class_addMethod(object_getClass(metadataClass),sel_registerName("retain"),(IMP)HDMetadataRetain,"@@:"),@"Register a custom-RR target without messaging or initializing it");
        categoryDefaultGetter=(const void *)method_getImplementation(class_getInstanceMethod(HDGeneratorFixture.class,@selector(initCategoryClass)));
        categoryCustomGetter=(const void *)method_getImplementation(class_getInstanceMethod(HDGeneratorFixture.class,@selector(__initCategoryClass)));
        categoryClassMethod=(const void *)method_getImplementation(class_getClassMethod(HDGeneratorFixture.class,@selector(initCategoryClass)));
        categoryOtherMethod=(const void *)method_getImplementation(class_getInstanceMethod(HDGeneratorFixture.class,@selector(hd_categoryOnlyMethod)));
        Check(categoryDefaultGetter && categoryCustomGetter && categoryClassMethod && categoryOtherMethod,@"Category regression uses real getter and unrelated method implementations");
        Check(!class_getInstanceMethod(HDGeneratorFixture.class,@selector(initDynamicClass)) && !class_getInstanceMethod(HDGeneratorFixture.class,@selector(__initDynamicClass)),@"Dynamic property getter declarations have no runtime method implementations");
        Check(!class_getInstanceMethod(HDGeneratorFixture.class,@selector(initDynamicText)) && !class_getInstanceMethod(HDGeneratorFixture.class,@selector(__initDynamicText)),@"Unrelated named-object dynamic getters have real property metadata without method implementations");
        Method implementedText=class_getInstanceMethod(HDGeneratorFixture.class,@selector(initImplementedText));
        char *implementedResult=implementedText?method_copyReturnType(implementedText):NULL;
        Check(implementedResult && strcmp(implementedResult,"@")==0,@"A real unrelated-object getter loses its named result and explicit family attribute in the runtime method encoding");free(implementedResult);
        // Runtime-registered metadata need not obey source language type rules.
        // These implementations are never invoked; inspect their encodings only.
        Check(class_addMethod(HDGeneratorFixture.class,sel_registerName("initInvalidClass"),(IMP)HDInvalidArgument,"#@:i"),@"Register a Class/init getter whose signature has an extra argument");
        Check(class_addMethod(HDGeneratorFixture.class,sel_registerName("__initInvalidText"),(IMP)HDInvalidArgument,"@@:i"),@"Register an erased named-object getter whose signature has an extra argument");
        Check(method_getNumberOfArguments(class_getInstanceMethod(HDGeneratorFixture.class,sel_registerName("initInvalidClass")))==3 && method_getNumberOfArguments(class_getInstanceMethod(HDGeneratorFixture.class,sel_registerName("__initInvalidText")))==3,@"Both malformed getter signatures reach the production argument-count rejection without being invoked");
        Check(class_addMethod(HDGeneratorFixture.class,sel_registerName("hd_invalidReturn"),(IMP)HDInvalidReturn,"[3i]@:"),@"Register an invalid array return encoding");
        Check(class_addMethod(HDGeneratorFixture.class,sel_registerName("hd_invalidArgument:"),(IMP)HDInvalidArgument,"v@:v"),@"Register an invalid void argument encoding");
        Check(class_addMethod(HDGeneratorFixture.class,sel_registerName("hd_oversizedArray:tail:"),(IMP)HDInvalidArgument,"v@:[1048576[1048576[1048576i]]]i"),@"Register an oversized nested array signature as metadata without invoking it or allocating that array");
        Check(class_addMethod(HDGeneratorFixture.class,sel_registerName("hd_oversizedArrayResult"),(IMP)HDInvalidReturn,"^[1048576[1048576[1048576i]]]@:"),@"Register an impossible array pointee in a method result without calling it");
        Check(class_addMethod(HDGeneratorFixture.class,sel_registerName("hd-badSelector"),(IMP)HDInvalidReturn,"v@:"),@"Register an unrepresentable selector identifier");
        Check(class_addMethod(HDGeneratorFixture.class,sel_registerName("hd_missingColon:tail"),(IMP)HDInvalidArgument,"v@:@"),@"Register a selector without its final colon");
        Check(class_addMethod(HDGeneratorFixture.class,sel_registerName("_Atomic:"),(IMP)HDInvalidArgument,"v@:i"),@"Register a keyword token not accepted as a selector piece");
        Check(class_addMethod(HDGeneratorFixture.class,sel_registerName("__attribute__"),(IMP)HDInvalidReturn,"v@:"),@"Register an attribute token as a no-argument selector");
        NSMutableString *longSelector=[NSMutableString string],*longTypes=[NSMutableString stringWithString:@"v@:"];
        for(NSUInteger i=0;i<257;i++){[longSelector appendString:@"x:"];[longTypes appendString:@"@"];}
        Check(class_addMethod(HDGeneratorFixture.class,sel_registerName(longSelector.UTF8String),(IMP)HDInvalidArgument,longTypes.UTF8String),@"Register a selector above the argument limit");
        objc_property_attribute_t invalidProperty[]={{"T","rv"},{"N",""}};
        Check(class_addProperty(HDGeneratorFixture.class,"hd_invalidVoidProperty",invalidProperty,2),@"Register an invalid qualified void property encoding");
        objc_property_attribute_t missingType[]={{"N",""}};
        Check(class_addProperty(HDGeneratorFixture.class,"hd_missingType",missingType,1),@"Register a property without type metadata");
        objc_property_attribute_t duplicateTypes[]={{"T","i"},{"T","d"},{"N",""}};
        Check(class_addProperty(HDGeneratorFixture.class,"hd_duplicateTypes",duplicateTypes,3),@"Register conflicting property type attributes");
        char *firstType=property_copyAttributeValue(class_getProperty(HDGeneratorFixture.class,"hd_duplicateTypes"),"T");
        Check(firstType && strcmp(firstType,"i")==0,@"Runtime type lookup retains the first encoding");free(firstType);
        objc_property_attribute_t invalidFirstType[]={{"T","rv"},{"T","i"},{"N",""}};
        Check(class_addProperty(HDGeneratorFixture.class,"hd_invalidFirstType",invalidFirstType,3),@"Register an invalid first type before a conflicting valid type");
        objc_property_attribute_t invalidAccessors[]={{"T","i"},{"N",""},{"G","bad:getter"},{"S","bad:setter:"}};
        Check(class_addProperty(HDGeneratorFixture.class,"hd_invalidAccessors",invalidAccessors,4),@"Register invalid custom property accessors");
        objc_property_attribute_t keywordProperty[]={{"T","i"},{"N",""}};
        Check(class_addProperty(HDGeneratorFixture.class,"return",keywordProperty,2),@"Runtime accepts a property name that is a source language keyword");
        objc_property_attribute_t keywordAccessors[]={{"T","i"},{"N",""},{"G","_Atomic"},{"S","__attribute__:"}};
        Check(class_addProperty(HDGeneratorFixture.class,"hd_keywordAccessors",keywordAccessors,4),@"Register unrepresentable keyword getter and setter tokens");
        objc_property_attribute_t duplicateAccessors[]={{"T","i"},{"N",""},{"G","hd_firstGetter"},{"G","hd_secondGetter"},{"S","hd_firstSetter:"},{"S","hd_secondSetter:"}};
        Check(class_addProperty(HDGeneratorFixture.class,"hd_duplicateAccessors",duplicateAccessors,6),@"Runtime accepts repeated custom accessor attribute keys");
        objc_property_attribute_t recoverAccessors[]={{"T","i"},{"N",""},{"G","bad:getter"},{"G","hd_recoveredGetter"},{"S","bad:setter:"},{"S","hd_recoveredSetter:"}};
        Check(class_addProperty(HDGeneratorFixture.class,"hd_recoverAccessors",recoverAccessors,6),@"Register valid accessors after malformed repeated keys");
        objc_property_attribute_t readonlySetter[]={{"T","i"},{"N",""},{"R",""},{"S","hd_ignoredSetter:"}};
        Check(class_addProperty(HDGeneratorFixture.class,"hd_readonlySetter",readonlySetter,4),@"Runtime accepts a readonly property with a conflicting setter");
        objc_property_attribute_t dynamicReadonly[]={{"T","i"},{"N",""},{"S","hd_dynamicSetter:"},{"R",""},{"D",""}};
        Check(class_addProperty(HDGeneratorFixture.class,"hd_dynamicReadonly",dynamicReadonly,5),@"Register a dynamic property with readonly after its setter");
        RegisterSetterMetadata(HDGeneratorFixture.class,nil);
        Protocol *setterProperties=objc_allocateProtocol("HDGeneratorSetterProperties");
        Check(setterProperties!=nil,@"Allocate protocol with object setter edge cases");
        if(setterProperties){
            RegisterSetterMetadata(Nil,setterProperties);
            // A required property can have an explicitly optional setter. Its
            // erased runtime parameter must be recovered without moving that
            // method to the property's requirement or the other +/- scope.
            for(unsigned instance=0;instance<2;instance++)for(unsigned custom=0;custom<2;custom++){
                NSString *name=[NSString stringWithFormat:@"hd_optional%@%@Object",instance?@"Instance":@"Class",custom?@"Custom":@"Default"];
                NSString *setter=custom?[name stringByAppendingString:@"Setter:"]:[NSString stringWithFormat:@"set%@%@:",[name substringToIndex:1].uppercaseString,[name substringFromIndex:1]];
                objc_property_attribute_t attributes[]={{"T","@\"NSString\""},{"N",""},{"C",""},{"S",setter.UTF8String}};
                protocol_addProperty(setterProperties,name.UTF8String,attributes,custom?4:3,YES,instance);
                protocol_addMethodDescription(setterProperties,sel_registerName(setter.UTF8String),"v@:@",NO,instance);
                protocol_addMethodDescription(setterProperties,sel_registerName(setter.UTF8String),"v@:@",NO,instance);
                protocol_addMethodDescription(setterProperties,sel_registerName(setter.UTF8String),"v@:@",NO,!instance);
            }
            objc_property_attribute_t first[]={{"T","i"},{"N",""},{"R",""}};
            objc_property_attribute_t duplicate[]={{"T","@\"NSString\""},{"N",""},{"C",""},{"S","hd_duplicateObjectSetter:"}};
            protocol_addProperty(setterProperties,"hd_duplicateSetterProperty",first,3,YES,YES);
            protocol_addProperty(setterProperties,"hd_duplicateSetterProperty",duplicate,4,YES,YES);
            protocol_addMethodDescription(setterProperties,sel_registerName("hd_duplicateObjectSetter:"),"v@:@",YES,YES);
            objc_registerProtocol(setterProperties);
            Check(protocol_getProperty(setterProperties,"hd_optionalInstanceDefaultObject",YES,YES)!=NULL && protocol_getMethodDescription(setterProperties,sel_registerName("setHd_optionalInstanceDefaultObject:"),NO,YES).name!=NULL && protocol_getMethodDescription(setterProperties,sel_registerName("setHd_optionalInstanceDefaultObject:"),YES,YES).name==NULL,@"The fixture really has a required object property and an optional-only setter description");
            Check(class_addProtocol(HDGeneratorBase.class,setterProperties),@"Adopt setter-edge protocol for production generation");
        }
        Protocol *duplicates=objc_allocateProtocol("HDGeneratorDuplicateProperties");
        Check(duplicates!=nil,@"Allocate protocol with duplicate property metadata");
        if(duplicates){
            objc_property_attribute_t scalar[]={{"T","i"},{"N",""},{"R",""}};
            objc_property_attribute_t otherType[]={{"T","d"},{"N",""},{"R",""}};
            protocol_addProperty(duplicates,"duplicateValue",scalar,3,YES,YES);
            protocol_addProperty(duplicates,"duplicateValue",otherType,3,YES,YES);
            protocol_addProperty(duplicates,"duplicateValue",scalar,3,YES,NO);
            protocol_addProperty(duplicates,"duplicateValue",otherType,3,YES,NO);
            objc_registerProtocol(duplicates);
            Check(class_addProtocol(HDGeneratorBase.class,duplicates),@"Adopt dynamic protocol so its metadata is generated");
        }
        Protocol *duplicateMethods=objc_allocateProtocol("HDGeneratorDuplicateMethods");
        Check(duplicateMethods!=nil,@"Allocate protocol with duplicate method descriptions");
        if(duplicateMethods){
            for(unsigned instance=0;instance<2;instance++){
                SEL selector=sel_registerName("hd_duplicateMethod");
                const char *requiredType=instance?"i@:":"q@:";
                protocol_addMethodDescription(duplicateMethods,selector,requiredType,YES,instance);
                protocol_addMethodDescription(duplicateMethods,selector,requiredType,YES,instance);
                protocol_addMethodDescription(duplicateMethods,selector,"d@:",NO,instance);
                SEL optional=sel_registerName("hd_optionalMethod");
                protocol_addMethodDescription(duplicateMethods,optional,"v@:",NO,instance);
                protocol_addMethodDescription(duplicateMethods,optional,"v@:",NO,instance);
            }
            objc_registerProtocol(duplicateMethods);
            Check(class_addProtocol(HDGeneratorBase.class,duplicateMethods),@"Adopt dynamic duplicate-method protocol");
        }
        Protocol *deallocMetadata=objc_allocateProtocol("HDGeneratorDeallocMetadata");
        Check(deallocMetadata!=nil,@"Allocate protocol with an invalid ARC dealloc result");
        if(deallocMetadata){
            objc_property_attribute_t defaultGetter[]={{"T","i"},{"N",""},{"R",""},{"D",""}};
            objc_property_attribute_t customGetter[]={{"T","@"},{"N",""},{"R",""},{"G","dealloc"}};
            protocol_addProperty(deallocMetadata,"dealloc",defaultGetter,4,YES,YES);
            protocol_addProperty(deallocMetadata,"hd_deallocGetter",customGetter,4,YES,YES);
            protocol_addProperty(deallocMetadata,"dealloc",defaultGetter,4,YES,NO);
            protocol_addMethodDescription(deallocMetadata,sel_registerName("dealloc"),"i@:",YES,YES);
            protocol_addMethodDescription(deallocMetadata,sel_registerName("dealloc"),"i@:",YES,NO);
            protocol_addMethodDescription(deallocMetadata,sel_registerName("__dealloc"),"i@:",YES,YES);
            protocol_addMethodDescription(deallocMetadata,sel_registerName("dealloc:"),"i@:i",YES,YES);
            objc_registerProtocol(deallocMetadata);
            Check(class_addProtocol(HDGeneratorBase.class,deallocMetadata),@"Adopt invalid-result protocol without replacing a live object's dealloc");
        }
        Protocol *validDealloc=objc_allocateProtocol("HDGeneratorValidDealloc");
        Check(validDealloc!=nil,@"Allocate protocol with a valid dealloc result");
        if(validDealloc){
            objc_property_attribute_t differentGetter[]={{"T","i"},{"N",""},{"R",""},{"G","hd_otherGetter"}};
            protocol_addProperty(validDealloc,"dealloc",differentGetter,4,YES,YES);
            protocol_addMethodDescription(validDealloc,sel_registerName("dealloc"),"v@:",YES,YES);
            objc_registerProtocol(validDealloc);
            Check(class_addProtocol(HDGeneratorBase.class,validDealloc),@"Adopt valid-result protocol");
        }
        Protocol *initProperties=objc_allocateProtocol("HDGeneratorInitProperties");
        Check(initProperties!=nil,@"Allocate protocol with property-only Class/init getters");
        if(initProperties){
            objc_property_attribute_t classType[]={{"T","#"},{"N",""},{"R",""}};
            objc_property_attribute_t customGetter[]={{"T","#"},{"N",""},{"R",""},{"G","__initProtocolClass"}};
            protocol_addProperty(initProperties,"initProtocolClass",classType,3,YES,YES);
            protocol_addProperty(initProperties,"protocolClass",customGetter,4,YES,YES);
            protocol_addProperty(initProperties,"initProtocolClass",classType,3,YES,NO);
            protocol_addProperty(initProperties,"initProtocolWithEntry",classType,3,YES,YES);
            protocol_addProperty(initProperties,"initProtocolOptionalEntry",classType,3,YES,YES);
            objc_property_attribute_t namedType[]={{"T","@\"NSString\""},{"N",""},{"R",""}};
            protocol_addProperty(initProperties,"initProtocolText",namedType,3,YES,YES);
            protocol_addMethodDescription(initProperties,sel_registerName("initProtocolClass"),"#@:",YES,NO);
            protocol_addMethodDescription(initProperties,sel_registerName("initProtocolWithEntry"),"#@:",YES,YES);
            protocol_addMethodDescription(initProperties,sel_registerName("initProtocolOptionalEntry"),"#@:",NO,YES);
            objc_registerProtocol(initProperties);
            Check(!protocol_getMethodDescription(initProperties,sel_registerName("initProtocolClass"),YES,YES).name && !protocol_getMethodDescription(initProperties,sel_registerName("__initProtocolClass"),YES,YES).name,@"Adding a protocol property does not invent runtime method entries");
            Check(class_addProtocol(HDGeneratorBase.class,initProperties),@"Adopt property-only getter protocol for production generation");
        }
        NSString *image=@(_dyld_get_image_name(0));
        Check(metadataInitializations==0,@"The metadata-only class has not been initialized before generation");
        NSDictionary *summary=HDGenerateHeaders(image,root,&error);
        Check(metadataInitializations==0 && metadataRetains==0,@"Exporting class inventory and declarations never triggers the target's +initialize or custom +retain");
        Check(summary!=nil,error.localizedDescription?:@"Generate fixture headers");
        if(!summary)return 1;
        NSArray *files=summary[@"files"];
        Check(files.count>4 && [NSSet setWithArray:files].count==files.count,@"Unique complete output manifest");
        for(NSString *file in files)Check([NSData dataWithContentsOfFile:[root stringByAppendingPathComponent:file]].length>0,@"Manifest references a nonempty file");
        NSString *(^read)(NSString *)=^NSString *(NSString *file){return [NSString stringWithContentsOfFile:[root stringByAppendingPathComponent:file] encoding:NSUTF8StringEncoding error:nil]?:@"";};
        Check([read(@"HDGeneratorUninitialized.h") containsString:@"- (int)uninitializedValue;"] && metadataInitializations==0,@"An uninitialized target is exported without messaging it");
        NSString *classHeader=read(@"HDGeneratorFixture.h");
        Check(![classHeader containsString:@"#import <Foundation/Foundation.h>"] && [read(@"HDGeneratorBase.h") containsString:@"#import <objc/NSObject.h>"],@"Generated classes import the external root without predefining all Foundation classes");
        Check([classHeader containsString:@"#import \"HDGeneratorBase.h\""] && [classHeader containsString:@" : HDGeneratorBase <HDGeneratorChild, NSCopying>"],@"Superclass and protocol adoption");
        Check([classHeader containsString:@"#import \"HDGeneratorChild-Protocol.h\""],@"Adopted protocol file imported");
        Check([classHeader containsString:@"#import \"NSCopying-Protocol.h\""],@"SDK protocol dependency is retained");
        Check([classHeader containsString:@"copyWithZone:(NSZone *)arg1;"],@"Known Foundation opaque pointers retain SDK type identity");
        NSString *copying=read(@"NSCopying-Protocol.h");
        Check([copying containsString:@"@protocol NSCopying"] && [copying containsString:@"copyWithZone:"] && [copying containsString:@"#pragma clang diagnostic ignored \"-Wduplicate-protocol\""] && [copying containsString:@"#pragma clang diagnostic pop"],@"Dumped SDK protocol is readable and can coexist with Foundation imports");
        Check([classHeader containsString:@"getter=displayTitle"] && [classHeader containsString:@"setter=renameTitle:"] && [classHeader containsString:@"nonatomic"] && [classHeader containsString:@"copy"],@"Custom property attributes");
        Check(![classHeader containsString:@"\n- (void)renameTitle:(id)"] && ![classHeader containsString:@"\n- (void)setDelegate:(id)"],@"Accepted named-object properties declare their setters without conflicting erased id signatures");
        NSString *setterHeader=read(@"HDGeneratorSetterProperties-Protocol.h");
        for(unsigned instance=0;instance<2;instance++)for(unsigned custom=0;custom<2;custom++){
            NSString *name=[NSString stringWithFormat:@"hd_optional%@%@Object",instance?@"Instance":@"Class",custom?@"Custom":@"Default"];
            NSString *setter=custom?[name stringByAppendingString:@"Setter:"]:[NSString stringWithFormat:@"set%@%@:",[name substringToIndex:1].uppercaseString,[name substringFromIndex:1]];
            NSString *declaration=[NSString stringWithFormat:@"%c (void)%@(NSString *)arg1;",instance?'-':'+',setter];
            NSRange location=[setterHeader rangeOfString:declaration];
            NSString *prefix=location.location==NSNotFound?@"":[setterHeader substringToIndex:location.location];
            NSRange required=[prefix rangeOfString:@"@required\n" options:NSBackwardsSearch],optional=[prefix rangeOfString:@"@optional\n" options:NSBackwardsSearch];
            Check(PropertyCount(setterHeader,name)==1 && location.location!=NSNotFound && [setterHeader componentsSeparatedByString:declaration].count==2 && optional.location!=NSNotFound && (required.location==NSNotFound || optional.location>required.location),@"Default/custom object setters preserve one typed optional declaration for both instance and class properties");
            Check([setterHeader containsString:[NSString stringWithFormat:@"\n%c (void)%@(id)arg1;",instance?'+':'-',setter]],@"A matching selector in the opposite class/instance scope keeps its independent erased runtime type");
            Check([[summary[@"warnings"] componentsJoinedByString:@"\n"] containsString:[NSString stringWithFormat:@"Protocol HDGeneratorSetterProperties setter %@ has a different requirement than its property",setter]],@"Requirement/type recovery reports its protocol and setter");
        }
        for(NSString *header in @[classHeader,setterHeader]){
            for(NSString *selector in @[@"hd_omittedPropertySetter",@"hd_omittedDeallocSetter",@"hd_readonlyObjectSetter",@"hd_spareObjectSetter"])
                Check([header containsString:[NSString stringWithFormat:@"\n- (void)%@:(id)arg1;",selector]],@"Omitted properties, readonly metadata and ignored accessor attributes do not hide independent runtime methods");
            Check([header containsString:@"setter=hd_recoveredObjectSetter:"] && ![header containsString:@"\n- (void)hd_recoveredObjectSetter:"],@"First valid custom setter after malformed metadata is declared only by its named-object property");
            Check(PropertyCount(header,@"hd_defaultObject")==1 && ![header containsString:@"\n- (void)setHd_defaultObject:"],@"Default setter after an invalid custom accessor is declared only by the emitted property");
        }
        Check(PropertyCount(setterHeader,@"hd_duplicateSetterProperty")==1 && [setterHeader containsString:@"int hd_duplicateSetterProperty;"] && [setterHeader containsString:@"\n- (void)hd_duplicateObjectSetter:(id)arg1;"],@"A discarded duplicate object property cannot suppress a protocol method");
        Check([classHeader containsString:@"weak"] && [classHeader containsString:@"@property (class,"] && [classHeader containsString:@"totalCount;"],@"Weak and class property attributes");
        Check(PropertyCount(classHeader,@"title")==1 && PropertyCount(classHeader,@"totalCount")==1,@"Merged category properties cannot become duplicate declarations in the class interface");
        Check(PropertyCount(classHeader,@"keywordValue")==2,@"A class and instance property may retain the same name");
        NSString *duplicateHeader=read(@"HDGeneratorDuplicateProperties-Protocol.h");
        Check(PropertyCount(duplicateHeader,@"duplicateValue")==2 && ![duplicateHeader containsString:@"double duplicateValue;"],@"Protocol duplicates keep the first runtime property separately for class and instance scope");
        NSString *methodHeader=read(@"HDGeneratorDuplicateMethods-Protocol.h");
        Check([methodHeader containsString:@"- (int)hd_duplicateMethod;"] && [methodHeader containsString:@"+ (long long)hd_duplicateMethod;"] && [methodHeader componentsSeparatedByString:@"hd_duplicateMethod;"].count==3 && ![methodHeader containsString:@"(double)hd_duplicateMethod;"],@"Protocol selector deduplication retains separate class and instance methods and prefers required declarations");
        NSArray *methodSections=[methodHeader componentsSeparatedByString:@"@optional\n"];
        Check(methodSections.count==2 && [methodSections[1] containsString:@"- (void)hd_optionalMethod;"] && [methodSections[1] containsString:@"+ (void)hd_optionalMethod;"] && [methodHeader componentsSeparatedByString:@"hd_optionalMethod;"].count==3 && ![methodSections[1] containsString:@"hd_duplicateMethod;"],@"Optional-only selector duplicates retain one declaration per scope under optional");
        Check([classHeader containsString:@"_point;"] && [classHeader containsString:@"_flags : 3;"] && [classHeader containsString:@"_values[3];"],@"Struct, bitfield and array ivars");
        NSString *structs=read([image.lastPathComponent stringByAppendingString:@"-Structs.h"]);
        Check([structs containsString:@"#import <objc/objc.h>"] && [structs containsString:@"typedef struct _NSZone NSZone;"] && ![structs containsString:@"Foundation/Foundation.h"],@"Shared decoded types need only runtime primitives and the known opaque zone identity");
        Check([classHeader containsString:@"struct HD_HDGeneratorAligned _aligned;"] && [structs containsString:@"unsigned int : 0;"],@"Compiler-emitted zero-width bitfield survives in the generated layout");
        Check([classHeader containsString:@"void * /* function pointer; runtime encoding omits its signature */ _callback;"] && [classHeader containsString:@"setCallback:(void * /* function pointer; runtime encoding omits its signature */)arg1;"],@"Function pointer ivar and method do not acquire a fabricated pointer layer");
        Check([classHeader containsString:@"- (struct HD_HDGeneratorPoint)move:(struct HD_HDGeneratorPoint)arg1 context:(void *)arg2;"],@"Method argument and struct return decoding");
        Check([files containsObject:@"HD_HDGeneratorPoint.h"] && [files containsObject:@"HDUnion_HDGeneratorObjectUnion.h"] && [read(@"HD_HDGeneratorPoint.h") containsString:@"@interface HD_HDGeneratorPoint : NSObject"] && [read(@"HDUnion_HDGeneratorObjectUnion.h") containsString:@"@interface HDUnion_HDGeneratorObjectUnion : NSObject"],@"Real classes matching generated struct/union tags still have their own interfaces and manifest entries");
        Check([structs containsString:@"@class HD_HDGeneratorPoint;\n"] && [structs containsString:@"struct HD_HDGeneratorPoint;\n"] && ![structs containsString:@"typedef struct HD_HDGeneratorPoint "] && [structs containsString:@"@class HDUnion_HDGeneratorObjectUnion;\n"] && [structs containsString:@"union HDUnion_HDGeneratorObjectUnion;\n"] && ![structs containsString:@"typedef union HDUnion_HDGeneratorObjectUnion "],@"The real shared header keeps both namespaces without typedef collisions");
        Check([classHeader containsString:@"HD_HDGeneratorPoint * pointObject;"] && [classHeader containsString:@"HDUnion_HDGeneratorObjectUnion * unionObject;"],@"Named-object properties keep their real class names while value ivars/results use explicit aggregate tags");
        Check([classHeader containsString:@"- (long long)combine:(long long)arg1 :(long long)arg2;"],@"Legal empty selector keyword pieces are exported");
        Check([classHeader containsString:@"- (void)int:(long long)arg1;"] && [classHeader containsString:@"- (long long)return;"] && [classHeader containsString:@"getter=return"] && [classHeader containsString:@"keywordValue;"],@"Legal keyword method names and custom accessors retain their selector spelling");
        Check(![classHeader containsString:@"int return;"],@"A keyword property name cannot become an invalid declaration");
        Check(![classHeader containsString:@"_Atomic:"] && ![classHeader containsString:@"__attribute__;"] && ![classHeader containsString:@"getter=_Atomic"] && ![classHeader containsString:@"setter=__attribute__"] && [classHeader containsString:@"int hd_keywordAccessors;"],@"Non-selector keyword tokens are omitted or use default property accessors");
        Check([classHeader containsString:@"__int128 _wideInteger;"] && [classHeader containsString:@"- (unsigned __int128)wideValue:(__int128)arg1;"],@"Compiler-emitted 128-bit ivar, result and argument remain scalar values");
        Check([classHeader containsString:@"const int (*_constantValues)[3];"],@"Read-only pointer-to-array ivar preserves its element qualifier and parentheses");
        Check([classHeader containsString:@"_Atomic(int) _atomicCount;"] && [classHeader containsString:@"_Atomic(int *) _atomicPointer;"] && [classHeader containsString:@"_Atomic(id) _atomicObject;"],@"Compiler-emitted C11 atomic scalar and pointers retain their atomic identity");
        Check([classHeader containsString:@"int _Complex _complexCount;"],@"Compiler-emitted integer complex ivar retains both components");
        // Clang also erases the named pointee's class behind '^', leaving ^@.
        Check([classHeader containsString:@"id __unsafe_unretained /* ARC ownership unavailable */ *_objectStorage;"] && [classHeader containsString:@"id __unsafe_unretained /* ARC ownership unavailable */ *_namedObjectStorage;"] && [classHeader containsString:@"id __unsafe_unretained /* ARC ownership unavailable */ (*_objectRows)[3];"],@"Compiler-emitted object storage pointers have declarable ARC ownership in ivars and array pointees");
        Check([classHeader containsString:@"id __unsafe_unretained /* ARC ownership unavailable */ *objectStorage;"] && [classHeader containsString:@"- (id __unsafe_unretained /* ARC ownership unavailable */ *)objectStorage;"] && [classHeader containsString:@"- (void)readObject:(id __unsafe_unretained /* ARC ownership unavailable */ *)arg1;"] && [structs containsString:@"id __unsafe_unretained /* ARC ownership unavailable */ *items_0;"],@"The same ownership fallback covers properties, method parameters/results and aggregate fields");
        Check([classHeader containsString:@"- (void * /* invalid array return type */)hd_invalidReturn;"] && [classHeader containsString:@"- (void)hd_invalidArgument:(void * /* invalid void argument type */)arg1;"],@"Invalid runtime method types produce annotated declarable signatures");
        Check([classHeader containsString:@"- (void)hd_oversizedArray:(void * /* array size exceeds Clang limit */)arg1 tail:(int)arg2;"] && [classHeader containsString:@"- (void * /* array size exceeds Clang limit */ *)hd_oversizedArrayResult;"] && [[summary[@"warnings"] componentsJoinedByString:@"\n"] containsString:@"61-bit byte-size limit"],@"Oversized array metadata produces annotated declarations and diagnostics while preserving later method arguments");
        Check([classHeader containsString:@"- (void)consumeObjects:(id __unsafe_unretained /* ARC ownership unavailable */ [3])arg1;"],@"Compiler-emitted object array parameters retain bounds and declarable ARC ownership");
        Check([classHeader containsString:@"union HDUnion_HDGeneratorObjectUnion _objectUnion;"] && [classHeader containsString:@"- (union HDUnion_HDGeneratorObjectUnion)unionValue:(union HDUnion_HDGeneratorObjectUnion)arg1;"] && [structs containsString:@"id __unsafe_unretained /* ARC ownership unavailable */ object_3;"] && [structs containsString:@"id __unsafe_unretained /* ARC ownership unavailable */ objects_1[2];"] && [structs containsString:@"id __unsafe_unretained /* ARC ownership unavailable */ value_0;"],@"Real union ivar and by-value method preserve their layouts without inferred strong union members");
        Check([classHeader containsString:@"struct HD_HDGeneratorObjectFields _objectFields;"] && [structs containsString:@"struct HD_HDGeneratorObjectFields {\n    id object_0;\n    int count_1;\n    id second_2;\n    NSString * named_3;\n    id<NSCopying> qualified_4;\n    id __unsafe_unretained /* ARC ownership unavailable */ *storage_5;\n    _Atomic(id) atomicObject_6;\n    NSObject * last_7;"],@"Compiler-emitted plain id, named/protocol objects, pointer and atomic storage preserve adjacent field labels and types");
        Check(![structs containsString:@"@class count;"] && ![structs containsString:@"@class integer;"] && ![structs containsString:@"@class atomicObject;"] && ![structs containsString:@"@class last;"],@"Real aggregate field labels do not become invented class declarations");
        Check([classHeader containsString:@"- (Class)initClass:(long long)arg1 __attribute__((objc_method_family(none))) /* ARC method family unavailable */;"] && [classHeader containsString:@"- (Class)__initClass __attribute__((objc_method_family(none))) /* ARC method family unavailable */;"],@"Class-returning init names retain a declarable ARC family fallback even after leading underscores");
        Check([classHeader containsString:@"- (Class)initializeFixture;"] && [classHeader containsString:@"+ (Class)initClass;"],@"Lowercase init continuations and class methods do not acquire an instance-init fallback");
        NSRange primaryEnd=[classHeader rangeOfString:@"\n@end\n"];
        NSString *primary=primaryEnd.location==NSNotFound?@"":[classHeader substringToIndex:primaryEnd.location];
        NSString *categories=primaryEnd.location==NSNotFound?@"":[classHeader substringFromIndex:NSMaxRange(primaryEnd)];
        Check(recoveredGetterSymbols>=2 && PropertyCount(primary,@"initCategoryClass")==1 && PropertyCount(primary,@"categoryClass")==1,@"Category properties remain in the primary interface and symbol recovery is exercised");
        for(NSString *getter in @[@"initCategoryClass",@"__initCategoryClass"]){
            NSString *declaration=[NSString stringWithFormat:@"- (Class)%@ __attribute__((objc_method_family(none))) /* ARC method family unavailable */;",getter];
            Check([primary containsString:declaration] && ![categories containsString:declaration] && [classHeader componentsSeparatedByString:declaration].count==2,@"Default and custom property getters retain their ARC annotation exactly once before the primary @end");
        }
        Check([primary containsString:@"// Merged property getter; category HeaderDumpGetterFixture recovered from an exported implementation symbol."],@"Relocated getters preserve category provenance");
        Check([categories containsString:@"@interface HDGeneratorFixture (HeaderDumpGetterFixture)"] && [categories containsString:@"- (long long)hd_categoryOnlyMethod;"] && [categories containsString:@"+ (Class)initCategoryClass;"] && ![primary containsString:@"+ (Class)initCategoryClass;"],@"Unrelated methods and a class method sharing an instance getter's selector remain in their category");
        Check(PropertyCount(primary,@"initDynamicClass")==1 && PropertyCount(primary,@"dynamicClass")==1 && [primary containsString:@"Class initDynamicClass; // @dynamic"] && [primary containsString:@"getter=__initDynamicClass"],@"Dynamic properties retain both default/custom getter and property metadata");
        for(NSString *getter in @[@"initDynamicClass",@"__initDynamicClass"]){
            NSString *declaration=[NSString stringWithFormat:@"- (Class)%@ __attribute__((objc_method_family(none))) /* ARC method family unavailable */;",getter];
            Check([primary containsString:declaration] && [classHeader componentsSeparatedByString:declaration].count==2,@"Class/init dynamic properties get one declarable annotated getter before the primary @end");
        }
        Check([primary containsString:@"// Getter declaration recovered from property metadata; no runtime method entry."],@"Property-only getter declarations explain their metadata source");
        for(NSArray<NSString *> *entry in @[@[@"initInvalidClass",@"Class"],@[@"__initInvalidText",@"NSString *"]]){
            NSString *declaration=[NSString stringWithFormat:@"- (%@)%@ __attribute__((objc_method_family(none))) /* ARC method family unavailable */;",entry[1],entry[0]];
            Check([primary containsString:declaration] && [classHeader componentsSeparatedByString:declaration].count==2,@"An omitted inconsistent getter method cannot hide the accepted property's ARC recovery declaration");
        }
        Check(PropertyCount(primary,@"initInvalidClass")==1 && PropertyCount(primary,@"invalidText")==1 && [primary containsString:@"// Getter declaration recovered from property metadata; runtime method signature was omitted."],@"Malformed getter recovery preserves property metadata and explains why its signature was replaced");
        for(NSString *getter in @[@"initDynamicText",@"__initDynamicText",@"initImplementedText"]){
            NSString *declaration=[NSString stringWithFormat:@"- (NSString *)%@ __attribute__((objc_method_family(none))) /* ARC method family unavailable */;",getter];
            Check([primary containsString:declaration] && [classHeader componentsSeparatedByString:declaration].count==2,@"Unrelated named-object init getters preserve the property's result and one ARC family fallback before the primary @end, with or without a method entry");
        }
        Check([primary containsString:@"- (HDGeneratorUninitialized *)initUninitialized __attribute__((objc_method_family(none))) /* ARC method family unavailable */;"] && metadataInitializations==0 && metadataRetains==0,@"Checking an unrelated custom-RR return hierarchy never retains or initializes that target class");
        Check([primary containsString:@"- (NSString<NSCopying> *)initQualifiedText __attribute__((objc_method_family(none))) /* ARC method family unavailable */;"],@"Protocol qualifiers do not hide the named unrelated result class");
        Check(PropertyCount(primary,@"initDynamicText")==1 && PropertyCount(primary,@"dynamicText")==1 && PropertyCount(primary,@"initImplementedText")==1 && [primary containsString:@"NSString * initDynamicText; // @dynamic"],@"Named-object fallback keeps original properties and dynamic metadata");
        for(NSString *getter in @[@"initBase",@"initPeer",@"initDescendant",@"initDynamicAny",@"initUnknownResult",@"initializeText",@"initClassText"])
            Check(![primary containsString:[getter stringByAppendingString:@" __attribute__((objc_method_family(none)))"]],@"Related classes, id, lowercase init continuations and class properties keep their normal method-family inference");
        NSString *deallocHeader=read(@"HDGeneratorDeallocMetadata-Protocol.h");
        Check([deallocHeader containsString:@"// Omitted under ARC (dealloc must return void): - (int)dealloc;"] && ![deallocHeader containsString:@"\n- (int)dealloc;"],@"Invalid instance dealloc result remains readable without becoming an illegal ARC declaration");
        Check([deallocHeader containsString:@"// Omitted under ARC (dealloc getter must return void): @property (nonatomic, readonly, assign) int dealloc; // @dynamic"] && [deallocHeader containsString:@"// Omitted under ARC (dealloc getter must return void): @property (nonatomic, readonly, getter=dealloc, assign) id hd_deallocGetter;"],@"Default and custom instance dealloc getters retain their property metadata only in comments, including dynamic metadata");
        Check(PropertyCount(deallocHeader,@"hd_deallocGetter")==0 && PropertyCount(deallocHeader,@"dealloc")==1 && [deallocHeader containsString:@"\n@property (class, nonatomic, readonly, assign) int dealloc;"],@"Instance dealloc properties cannot publish an invalid implicit getter while the class property stays declarable");
        Check([read(@"HDGeneratorValidDealloc-Protocol.h") containsString:@"\n@property (nonatomic, readonly, getter=hd_otherGetter, assign) int dealloc;"],@"A property named dealloc is legal when a different effective getter is declared");
        Check([deallocHeader containsString:@"\n+ (int)dealloc;"] && [deallocHeader containsString:@"\n- (int)__dealloc;"] && [deallocHeader containsString:@"\n- (int)dealloc:(int)arg1;"] && [read(@"HDGeneratorValidDealloc-Protocol.h") containsString:@"\n- (void)dealloc;"],@"Only the exact unary instance dealloc with a non-void result is omitted");
        Check([classHeader containsString:@"void * /* unknown */ hd_invalidVoidProperty;"],@"Qualified void property uses a declarable pointer fallback");
        Check([classHeader containsString:@"int hd_duplicateTypes;"] && ![classHeader containsString:@"double hd_duplicateTypes;"] && [classHeader containsString:@"void * /* unknown */ hd_invalidFirstType;"],@"Duplicate type attributes match the first runtime encoding and preserve its annotated fallback when invalid");
        Check([classHeader containsString:@"void * /* unknown */ hd_missingType;"] && [classHeader containsString:@"int hd_invalidAccessors;"] && ![classHeader containsString:@"getter=bad"] && ![classHeader containsString:@"setter=bad"],@"Invalid property metadata keeps a declarable type and default accessor fallback");
        Check([classHeader containsString:@"getter=hd_firstGetter"] && [classHeader containsString:@"setter=hd_firstSetter:"] && ![classHeader containsString:@"hd_secondGetter"] && ![classHeader containsString:@"hd_secondSetter"],@"Repeated accessor attributes cannot create multiple conflicting getter or setter declarations");
        Check([classHeader containsString:@"getter=hd_recoveredGetter"] && [classHeader containsString:@"setter=hd_recoveredSetter:"],@"Malformed accessor metadata does not hide a later valid accessor");
        Check([classHeader containsString:@"readonly, assign) int hd_readonlySetter; // readonly metadata also names setter=hd_ignoredSetter:"] && [classHeader containsString:@"readonly, assign) int hd_dynamicReadonly; // @dynamic; readonly metadata also names setter=hd_dynamicSetter:"],@"Readonly properties retain conflicting setter metadata only in comments, regardless of attribute order");
        NSString *warnings=[summary[@"warnings"] componentsJoinedByString:@"\n"];
        for(NSString *getter in @[@"initInvalidClass",@"__initInvalidText"]){
            Check([warnings containsString:[@"Inconsistent signature for " stringByAppendingString:getter]] && [warnings containsString:[NSString stringWithFormat:@"Property getter %@ has an incompatible init-family result and runtime method signature was omitted",getter]],@"Malformed getter diagnostics retain both signature failure and property-based ARC recovery");
        }
        NSString *initHeader=read(@"HDGeneratorInitProperties-Protocol.h");
        Check(PropertyCount(initHeader,@"initProtocolClass")==2 && PropertyCount(initHeader,@"protocolClass")==1 && [initHeader containsString:@"getter=__initProtocolClass"],@"Protocol property-only recovery preserves property metadata and separate class/instance properties");
        NSRange initEnd=[initHeader rangeOfString:@"\n@end\n" options:NSBackwardsSearch];
        for(NSString *getter in @[@"initProtocolClass",@"__initProtocolClass"]){
            NSString *declaration=[NSString stringWithFormat:@"- (Class)%@ __attribute__((objc_method_family(none))) /* ARC method family unavailable */;",getter];
            NSRange location=[initHeader rangeOfString:declaration];
            NSString *prefix=location.location==NSNotFound?@"@":[initHeader substringToIndex:location.location];
            NSRange required=[prefix rangeOfString:@"@required\n" options:NSBackwardsSearch],optional=[prefix rangeOfString:@"@optional\n" options:NSBackwardsSearch];
            BOOL placed=location.location!=NSNotFound && initEnd.location!=NSNotFound && NSMaxRange(location)<=initEnd.location && [initHeader componentsSeparatedByString:declaration].count==2 && required.location!=NSNotFound && (optional.location==NSNotFound || required.location>optional.location);
            if(!placed)fprintf(stderr,"DIAG getter=%s found=%d end=%lu occurrences=%lu required=%lu optional=%lu\n--- HDGeneratorInitProperties-Protocol.h ---\n%s\n--- end ---\n",getter.UTF8String,location.location!=NSNotFound,(unsigned long)initEnd.location,(unsigned long)[initHeader componentsSeparatedByString:declaration].count-1,(unsigned long)required.location,(unsigned long)optional.location,initHeader.UTF8String);
            Check(placed,@"Property-only protocol instance getters have one annotated required declaration before @end");
            Check([warnings containsString:[NSString stringWithFormat:@"Protocol HDGeneratorInitProperties property getter %@ returns Class with an init-family name and has no runtime method declaration",getter]],@"Missing protocol getter warnings identify their protocol and selector");
        }
        Check([initHeader containsString:@"\n+ (Class)initProtocolClass;\n"] && ![initHeader containsString:@"+ (Class)initProtocolClass __attribute__"],@"A class method sharing an instance property's selector neither acquires nor suppresses the instance fallback");
        Check(PropertyCount(initHeader,@"initProtocolText")==1 && ![initHeader containsString:@"initProtocolText __attribute__"],@"A named-object protocol getter has no receiver hierarchy and does not acquire the class-only fallback");
        for(NSString *getter in @[@"initProtocolWithEntry",@"initProtocolOptionalEntry"]){
            NSString *declaration=[NSString stringWithFormat:@"- (Class)%@ __attribute__((objc_method_family(none))) /* ARC method family unavailable */;",getter];
            Check([initHeader componentsSeparatedByString:declaration].count==2 && ![warnings containsString:[NSString stringWithFormat:@"Protocol HDGeneratorInitProperties property getter %@ ",getter]],@"Runtime method entries in either requirement section prevent duplicate property fallbacks");
        }
        NSRange optionalEntry=[initHeader rangeOfString:@"- (Class)initProtocolOptionalEntry "];
        Check(optionalEntry.location!=NSNotFound,@"An optional runtime getter is emitted");
        if(optionalEntry.location!=NSNotFound){
            NSString *prefix=[initHeader substringToIndex:optionalEntry.location];
            NSRange required=[prefix rangeOfString:@"@required\n" options:NSBackwardsSearch],optional=[prefix rangeOfString:@"@optional\n" options:NSBackwardsSearch];
            Check(optional.location!=NSNotFound && (required.location==NSNotFound || optional.location>required.location),@"An existing optional getter remains optional when a required property also names it");
        }
        Check([warnings containsString:@"Instance method dealloc returns int; ARC requires void"],@"Invalid dealloc diagnostics retain the original result and omission reason");
        Check([warnings containsString:@"Property dealloc uses instance getter dealloc; ARC requires void"] && [warnings containsString:@"Property hd_deallocGetter uses instance getter dealloc; ARC requires void"],@"Implicit dealloc getter diagnostics identify the property and omission reason");
        Check([warnings containsString:@"Property hd_duplicateTypes has duplicate type attributes"] && [warnings containsString:@"Property hd_invalidFirstType has duplicate type attributes"],@"Conflicting type metadata reports the affected properties");
        Check([warnings containsString:@"Class HDGeneratorFixture has duplicate instance property title"] && [warnings containsString:@"Class HDGeneratorFixture has duplicate class property totalCount"],@"Category property deduplication reports the affected class and scope");
        Check([warnings containsString:@"Protocol HDGeneratorDuplicateProperties has duplicate instance property duplicateValue"] && [warnings containsString:@"Protocol HDGeneratorDuplicateProperties has duplicate class property duplicateValue"],@"Protocol property deduplication reports the affected protocol and scope");
        Check([warnings containsString:@"Protocol HDGeneratorDuplicateMethods has duplicate instance method hd_duplicateMethod"] && [warnings containsString:@"Protocol HDGeneratorDuplicateMethods has duplicate class method hd_duplicateMethod"] && [warnings containsString:@"duplicate instance method hd_optionalMethod"] && [warnings containsString:@"duplicate class method hd_optionalMethod"],@"Duplicate protocol method diagnostics identify each selector and scope");
        Check([warnings containsString:@"Property name 'return' is not a declaration identifier; skipped."],@"Omitted keyword property reports its name and reason");
        Check([warnings containsString:@"Property hd_duplicateAccessors has duplicate getter attributes"] && [warnings containsString:@"Property hd_duplicateAccessors has duplicate setter attributes"],@"Duplicate accessor recovery reports both affected attribute kinds");
        Check([warnings containsString:@"Property hd_recoverAccessors has an invalid getter; ignored that accessor attribute."] && [warnings containsString:@"Property hd_recoverAccessors has an invalid setter; ignored that accessor attribute."],@"Discarding malformed accessor attributes reports recovery without incorrectly claiming the default was used");
        Check([warnings containsString:@"Property hd_readonlySetter is readonly but names setter=hd_ignoredSetter:"] && [warnings containsString:@"Property hd_dynamicReadonly is readonly but names setter=hd_dynamicSetter:"],@"Readonly/setter conflicts report the property and original accessor");
        Check([warnings containsString:@"Method selector '_Atomic:' has an unrepresentable identifier"] && [warnings containsString:@"Method selector '__attribute__' has an unrepresentable identifier"] && [warnings containsString:@"Property hd_keywordAccessors has an invalid getter"] && [warnings containsString:@"Property hd_keywordAccessors has an invalid setter"],@"Invalid keyword selectors and accessors report concrete diagnostics");
        Check([warnings containsString:@"Object storage pointer encoding omits ARC ownership"],@"Generated headers report unavailable storage ownership instead of implying it was recovered");
        Check([warnings containsString:@"Object array parameter encoding omits ARC ownership"],@"Generated method arrays report unavailable element ownership");
        Check([warnings containsString:@"Union object field encoding omits ARC ownership"],@"Generated union signatures explain the ownership fallback");
        Check([warnings containsString:@"Method initClass: returns Class with an init-family name"] && [warnings containsString:@"Method __initClass returns Class with an init-family name"],@"Unavailable init-family attributes are reported with their selectors");
        Check([warnings containsString:@"Property getter initDynamicClass has an incompatible init-family result and no runtime method entry"] && [warnings containsString:@"Property getter __initDynamicClass has an incompatible init-family result and no runtime method entry"],@"Property-only ARC fallbacks report each missing runtime getter");
        Check([warnings containsString:@"Property getter initDynamicText has an incompatible init-family result and no runtime method entry"] && [warnings containsString:@"Property getter __initDynamicText has an incompatible init-family result and no runtime method entry"] && [warnings containsString:@"Property getter initImplementedText has an incompatible init-family result; recovered its declaration from property metadata"],@"Named-object init diagnostics identify both absent and erased runtime getters");
        Check([warnings containsString:@"Method selector 'hd-badSelector' has an unrepresentable identifier"] && [warnings containsString:@"Method selector 'hd_missingColon:tail' cannot be represented"] && [warnings containsString:@"exceeds the 256-argument limit"],@"Skipped invalid or oversized selectors report a concrete reason");
        Check(![classHeader containsString:@"hd-badSelector"] && ![classHeader containsString:@"hd_missingColon:tail"] && ![classHeader containsString:@"x:(id)arg1"],@"Invalid selectors do not become broken declarations");
        Check([warnings containsString:@"Property hd_missingType has no type encoding"] && [warnings containsString:@"Property hd_invalidAccessors has an invalid getter"] && [warnings containsString:@"Property hd_invalidAccessors has an invalid setter"],@"Missing type and invalid accessor metadata are reported instead of silently discarded");
        Check([classHeader containsString:@"+ (void)perform:(id /* block; runtime encoding omits its signature */)arg1;"],@"Block argument fallback");
        NSString *protocol=read(@"HDGeneratorChild-Protocol.h");
        Check([protocol containsString:@"#import \"HDGeneratorParent-Protocol.h\""] && [protocol containsString:@"@protocol HDGeneratorChild <HDGeneratorParent>"],@"Parent protocol import");
        Check([protocol containsString:@"@required"] && [protocol containsString:@"@optional"] && [protocol containsString:@"optionalAction:"],@"Required and optional protocol members");
        Check([protocol containsString:@"- (long long)optionalCount;"] && [protocol containsString:@"- (void)setOptionalCount:(long long)arg1;"],@"Optional property accessors survive when runtime property descriptors are unavailable");
        Check([read(@"NSObject+Categories.h") containsString:@"hd_fixtureExtra"],@"External category methods attributed to image");
        Check(summary[@"warnings"]!=nil,@"Metadata diagnostics are present");
        CheckInventoryUnwind(image,root);
        CheckMemberUnwind(image,root);
        __block NSUInteger budgetChecks=0;error=nil;
        NSString *cancelledRoot=[root stringByAppendingString:@"-BudgetExpired"];
        NSDictionary *expired=HDGenerateHeadersControlled(image,cancelledRoot,^BOOL{return ++budgetChecks<8;},&error);
        Check(!expired && error.code==124 && budgetChecks==8 && [error.localizedDescription containsString:@"time budget"],@"A metadata budget stops real generation between units with timeout 124 instead of partial success");
        NSString *lateRoot=[root stringByAppendingString:@"-FinalWriteExpired"];
        NSString *finalHeader=[lateRoot stringByAppendingPathComponent:[image.lastPathComponent stringByAppendingString:@"-Structs.h"]];
        __block BOOL finalWriteObserved=NO;error=nil;
        NSDictionary *lateExpired=HDGenerateHeadersControlled(image,lateRoot,^BOOL{
            // Expire only after the actual final header is on disk. This
            // covers the publication boundary without timing a real disk write.
            if(access(finalHeader.fileSystemRepresentation,F_OK)==0){finalWriteObserved=YES;return NO;}
            return YES;
        },&error);
        Check(!lateExpired && error.code==124 && finalWriteObserved && [NSData dataWithContentsOfFile:finalHeader].length>0,@"Budget expiration during the final write cannot return a successful manifest; emitted headers remain available");
        Check([NSFileManager.defaultManager contentsOfDirectoryAtPath:cancelledRoot error:nil].count==0,@"An early metadata timeout does not publish a partial header set");
        NSString *missingRoot=[root stringByAppendingString:@"-UnloadedImage"];error=nil;
        NSArray *unloaded=HDDumpLoadedImages(@[@{@"path":@"/fixture/HeaderDumpNotLoaded.dylib",@"output":missingRoot}],nil,^BOOL{return YES;},&error);
        Check(!unloaded && error.code==69 && [error.localizedDescription containsString:@"not loaded"] && [error.localizedDescription containsString:@"ipsw"] && runtimeLoadAttempts==0 && ![NSFileManager.defaultManager fileExistsAtPath:missingRoot],@"An injected image that is not loaded fails clearly without dlopen, target initializers or an output directory");
        __block NSUInteger inventoryChecks=0;error=nil;
        NSArray *inventoryExpired=HDDumpLoadedImages(@[@{@"path":@"/fixture/HeaderDumpNotLoaded.dylib",@"output":missingRoot}],nil,^BOOL{return ++inventoryChecks<2;},&error);
        Check(!inventoryExpired && error.code==124 && inventoryChecks==2 && runtimeLoadAttempts==0 && ![NSFileManager.defaultManager fileExistsAtPath:missingRoot],@"Budget expiration inside the dyld inventory returns timeout 124 before a missing-image result, dlopen or generation");
        NSString *progressRoot=[root stringByAppendingString:@"-ProgressExpired"];error=nil;
        __block BOOL progressExpired=NO;
        __block NSUInteger progressCalls=0;
        NSArray *progressResult=HDDumpLoadedImages(@[@{@"path":image,@"output":progressRoot}],^(NSUInteger done,NSUInteger total,NSString *item){
            (void)item;progressCalls++;if(done==total)progressExpired=YES;
        },^BOOL{return !progressExpired;},&error);
        NSString *progressHeader=[progressRoot stringByAppendingPathComponent:[image.lastPathComponent stringByAppendingString:@"-Structs.h"]];
        Check(!progressResult && error.code==124 && progressCalls==2 && [NSData dataWithContentsOfFile:progressHeader].length>0 && runtimeLoadAttempts==0,@"The loaded-image path uses real generation without dlopen and rejects an expired final progress callback instead of publishing success");
        for(NSString *suffix in @[@"String",@"Proxy"]){
            NSString *sdkImage=[@"/fixture/Foundation" stringByAppendingString:suffix];
            NSString *destination=[root stringByAppendingString:[@"-Foundation" stringByAppendingString:suffix]];error=nil;
            NSDictionary *sdkSummary=HDGenerateHeaders(sdkImage,destination,&error);
            Check(sdkSummary!=nil,error.localizedDescription?:@"Generate real Foundation class metadata without the umbrella");
            NSString *className=[suffix isEqualToString:@"String"]?@"NSString":@"NSProxy";
            NSString *sdkHeader=[NSString stringWithContentsOfFile:[destination stringByAppendingPathComponent:[className stringByAppendingString:@".h"]] encoding:NSUTF8StringEncoding error:nil];
            Check([sdkHeader containsString:[@"@interface " stringByAppendingString:className]] && ![sdkHeader containsString:@"Foundation/Foundation.h"],@"SDK class output keeps its real interface without an umbrella redefinition");
        }
        NSArray<NSString *> *failureLeaves=@[@"HDGeneratorFixture.h",[image.lastPathComponent stringByAppendingString:@"-Structs.h"]];
        for(NSUInteger i=0;i<failureLeaves.count;i++){
            NSString *destination=[root stringByAppendingFormat:@"-WriteFailure-%lu",(unsigned long)i];error=nil;
            NSDictionary *failed=nil;writeFailureLeaf=failureLeaves[i];
            @try{failed=HDGenerateHeaders(image,destination,&error);}
            @finally{writeFailureLeaf=nil;}
            NSString *prefix=[NSString stringWithFormat:@"Cannot write header %@: ",failureLeaves[i]];
            Check(!failed && [error.domain isEqualToString:@"HeaderDump"] && error.code==74 && [error.localizedDescription hasPrefix:prefix] && error.localizedDescription.length>prefix.length,@"Class and shared-type header write failures use I/O exit code 74 with their filename and filesystem diagnostic");
            Check([NSData dataWithContentsOfFile:[destination stringByAppendingPathComponent:@"HDGeneratorBase.h"]].length>0,@"Header write failure retains previously generated headers for inspection");
        }
        CheckLongHeaderNames(root);
        CheckPreambleClassNames(root);
        CheckSkippedMemberBudget(image,root);
        CheckCaseHeaderNames(root);
        Check(metadataInitializations==0 && metadataRetains==0,@"Repeated, loaded-image, external-category and failed exports never message the custom-RR target");
        fprintf(stderr,"Header generator: %s (%lu failures)\n",failures?"FAILED":"passed",(unsigned long)failures);
        return failures?1:0;
    }
}
