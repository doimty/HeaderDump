#import "HDTypeDecoder.h"
#import <dispatch/dispatch.h>
#include <dlfcn.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

BOOL HDIdentifier(NSString *s) {
    if(!s.length || s.length>1024)return NO;
    for(NSUInteger i=0;i<s.length;i++){
        unichar c=[s characterAtIndex:i];
        if(!((c>='A'&&c<='Z')||(c>='a'&&c<='z')||c=='_'||(i>0&&c>='0'&&c<='9')))return NO;
    }return YES;
}
BOOL HDDeclarationIdentifier(NSString *s) {
    if(!HDIdentifier(s))return NO;
    static NSSet<NSString *> *reserved;static dispatch_once_t once;
    dispatch_once(&once, ^{
        // C11 plus Clang's GNU/ObjC spellings in the generated Objective-C
        // headers, plus macros provided by Clang and objc.h/stdbool.h.
        // A macro also expands in member/selector positions, changing the name
        // or making the declaration invalid. Typedef names remain scope-specific.
        // C++-only words such as class/new are identifiers in ObjC.
        reserved=[NSSet setWithArray:[@"auto break case char const continue default do double else enum extern float for goto if inline int long register restrict return short signed sizeof static struct switch typedef union unsigned void volatile while "
            "_Alignas _Alignof _Atomic _Bool _Complex _Generic _Imaginary _Noreturn _Static_assert _Thread_local _ExtInt _BitInt _Float16 _Decimal32 _Decimal64 _Decimal128 "
            "asm typeof __alignof __alignof__ __asm __asm__ __attribute __attribute__ __auto_type __bf16 __fp16 __float128 __ibm128 __int128 __complex __complex__ __const __const__ __imag __imag__ __inline __inline__ __label__ __real __real__ __restrict __restrict__ __signed __signed__ __thread __typeof __typeof__ __typeof_unqual __typeof_unqual__ __volatile __volatile__ "
            "__bridge __bridge_transfer __bridge_retained __bridge_retain __covariant __contravariant __kindof __objc_yes __objc_no _Nonnull _Nullable _Nullable_result _Null_unspecified "
            "__func__ __FUNCTION__ __PRETTY_FUNCTION__ __extension__ __private_extern__ __module_private__ __cdecl __stdcall __fastcall __thiscall __regcall __vectorcall __pascal "
            "__builtin_choose_expr __builtin_offsetof __builtin_FILE __builtin_FILE_NAME __builtin_FUNCTION __builtin_LINE __builtin_COLUMN __builtin_types_compatible_p __builtin_va_arg __builtin_ptrauth_type_discriminator __builtin_omp_required_simd_align __builtin_convertvector __builtin_vectorelements __builtin_bit_cast __builtin_available "
            // Object-like context macros registered by Clang's preprocessor.
            // They expand even without parentheses in class/member/selector names.
            "__LINE__ __FILE__ __DATE__ __TIME__ __COUNTER__ __FLT_EVAL_METHOD__ __BASE_FILE__ __INCLUDE_LEVEL__ __TIMESTAMP__ __FILE_NAME__ __MODULE__ "
            "bool true false YES NO nil Nil __strong __weak __autoreleasing __unsafe_unretained __nonnull __nullable __null_unspecified" componentsSeparatedByString:@" "]];
    });
    return ![reserved containsObject:s];
}
BOOL HDClassIdentifier(NSString *s) {
    if(!HDDeclarationIdentifier(s))return NO;
    static NSSet<NSString *> *runtimeNames;static dispatch_once_t once;
    dispatch_once(&once, ^{
        // objc.h defines these typedefs before our @class declarations;
        // structureHeader also declares NSZone. A dynamic runtime class with
        // one of these names cannot be redeclared in that generated header.
        runtimeNames=[NSSet setWithArray:@[@"id",@"Class",@"SEL",@"IMP",@"BOOL",@"objc_objectptr_t",@"NSZone"]];
    });
    return ![runtimeNames containsObject:s];
}
BOOL HDSelectorIdentifier(NSString *s) {
    if(!HDIdentifier(s))return NO;
    if(HDDeclarationIdentifier(s))return YES;
    static NSSet<NSString *> *allowed;static dispatch_once_t once;
    dispatch_once(&once, ^{
        // ParseObjCSelectorPiece accepts these keyword tokens (including their
        // aliases), but not every token that has an identifier-like spelling.
        allowed=[NSSet setWithArray:[@"auto break case char const continue default do double else enum extern float for goto if inline int long register restrict return short signed sizeof static struct switch typedef union unsigned void volatile while asm typeof _Bool _Complex __alignof __auto_type "
            "__alignof__ __asm __asm__ __complex __complex__ __const __const__ __inline __inline__ __restrict __restrict__ __signed __signed__ __typeof __typeof__ __volatile __volatile__" componentsSeparatedByString:@" "]];
    });
    return [allowed containsObject:s];
}
NSString *HDComment(NSString *text) {
    return [[[text stringByReplacingOccurrencesOfString:@"*/" withString:@"* /"] componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet] componentsJoinedByString:@" "];
}
NSString *HDDemangle(NSString *name) {
    typedef char *(*Demangle)(const char *,size_t,char *,size_t *,uint32_t);
    Demangle fn=(Demangle)dlsym(RTLD_DEFAULT,"swift_demangle");
    if(!fn)return nil;
    const char *input=name.UTF8String;char *out=fn(input,strlen(input),NULL,NULL,0);
    NSString *s=out?[NSString stringWithUTF8String:out]:nil;free(out);return s;
}
@interface HDType ()
// A lower bound, not a reconstructed ABI layout. In particular, aggregate
// padding/bitfields/atomic alignment are unavailable from this declaration tree.
@property(nonatomic) uint64_t minimumByteSize;
@end
@implementation HDType
- (instancetype)init { if((self=[super init])){_base=@"void * /* unknown */";_kind=@"scalar";_minimumByteSize=sizeof(void *);}return self; }
- (BOOL)isVoid {return [self.kind isEqualToString:@"scalar"] && ([self.base isEqualToString:@"void"] || [self.base isEqualToString:@"const void"]);}
- (NSString *)declaration:(NSString *)name {
    if([self.kind isEqualToString:@"pointer"]){
        NSString *n=[@"*" stringByAppendingString:name];
        if([self.child.kind isEqualToString:@"array"])n=[NSString stringWithFormat:@"(%@)",n];
        return [self.child declaration:n];
    }
    if([self.kind isEqualToString:@"array"])return [self.child declaration:[NSString stringWithFormat:@"%@[%lu]",name,(unsigned long)self.count]];
    if([self.kind isEqualToString:@"bitfield"]){
        // Zero-width bitfields are legal alignment barriers and must be unnamed.
        if(!self.count)return @"unsigned int : 0";
        return [NSString stringWithFormat:@"%@ %@ : %lu",self.count>32?@"unsigned long long":@"unsigned int",name,(unsigned long)self.count];
    }
    return name.length?[NSString stringWithFormat:@"%@ %@",self.base,name]:self.base;
}
- (NSString *)abstractType {
    if([self.kind isEqualToString:@"bitfield"])return [NSString stringWithFormat:@"unsigned long long /* bitfield:%lu */",(unsigned long)self.count];
    return [[self declaration:@""] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
}
@end

@interface HDTypeDecoder ()
@property(nonatomic,strong) NSMutableDictionary<NSString *,NSArray<NSDictionary *> *> *definitions;
@property(nonatomic,strong) NSMutableDictionary<NSString *,NSString *> *layouts;
@property(nonatomic,strong) NSMutableDictionary<NSString *,NSString *> *tags;
@property(nonatomic,strong) NSMutableArray<NSString *> *order;
@property(nonatomic,strong,readwrite) NSMutableSet<NSString *> *classes;
@property(nonatomic,strong,readwrite) NSMutableSet<NSString *> *protocols;
@property(nonatomic,strong,readwrite) NSMutableArray<NSString *> *warnings;
@property(nonatomic) NSUInteger metadataUnits;
@property(nonatomic) double lastMetadataYield;
@end
@implementation HDTypeDecoder
- (instancetype)init {
    if((self=[super init])){_definitions=[NSMutableDictionary dictionary];_layouts=[NSMutableDictionary dictionary];_tags=[NSMutableDictionary dictionary];_order=[NSMutableArray array];_classes=[NSMutableSet set];_protocols=[NSMutableSet set];_warnings=[NSMutableArray array];}return self;
}
- (void)checkpoint {
    if(!self.shouldContinue)return;
    if(!self.shouldContinue())@throw [NSException exceptionWithName:@"HDMetadataDeadline" reason:@"Injected metadata export exceeded its time budget; retry with --image." userInfo:nil];
    // Check each 32-unit batch and yield after about 5 ms of work. Counting
    // every fast runtime query as a separate sleep would exhaust large apps'
    // budget just scanning external category tables. Only this worker sleeps.
    if(++self.metadataUnits%32==0){
        struct timespec now;clock_gettime(CLOCK_MONOTONIC,&now);double time=now.tv_sec+now.tv_nsec/1e9;
        if(!self.lastMetadataYield)self.lastMetadataYield=time;
        if(time-self.lastMetadataYield>=0.005){struct timespec delay={.tv_nsec=1000000};nanosleep(&delay,NULL);self.lastMetadataYield=time;}
    }
}
- (void)warn:(NSString *)message {
    // A shared limitation can recur for every ivar/property/accessor in an
    // image. Do not let duplicates consume the bounded diagnostic budget and
    // hide a later distinct metadata error before summary deduplication.
    if([self.warnings containsObject:message])return;
    if(self.warnings.count<256)[self.warnings addObject:message];
    else if(self.warnings.count==256)[self.warnings addObject:@"Further metadata warnings suppressed."];
}
- (NSString *)quoted:(const char **)cursor end:(const char *)end {
    if(*cursor>=end || **cursor!='"')return @"";
    (*cursor)++;const char *start=*cursor;
    while(*cursor<end && **cursor!='"')(*cursor)++;
    NSString *s=[[NSString alloc] initWithBytes:start length:(NSUInteger)(*cursor-start) encoding:NSUTF8StringEncoding]?:@"";
    if(*cursor<end)(*cursor)++;else [self warn:@"Unterminated quoted type name."];return s;
}
- (NSUInteger)number:(const char **)cursor end:(const char *)end limit:(NSUInteger)limit overflow:(BOOL *)overflow {
    NSUInteger value=0;*overflow=NO;
    while(*cursor<end && **cursor>='0' && **cursor<='9'){
        NSUInteger digit=(NSUInteger)(**cursor-'0');
        if(value>(limit-digit)/10){*overflow=YES;value=limit;}
        else if(!*overflow)value=value*10+digit;
        (*cursor)++;
    }
    return value;
}
- (HDType *)parse:(const char **)cursor end:(const char *)end depth:(NSUInteger)depth fieldValue:(BOOL)fieldValue {
    [self checkpoint];
    HDType *t=[HDType new];
    if(depth>64 || *cursor>=end){[self warn:@"Truncated encoding or recursion limit; represented as void *. "];return t;}
    BOOL isConst=NO,isComplex=NO;
    while(*cursor<end && **cursor && strchr("rnNoORVj",**cursor)) {if(**cursor=='r')isConst=YES;if(**cursor=='j')isComplex=YES;(*cursor)++;}
    if(*cursor>=end){[self warn:@"Type qualifiers have no underlying type; represented as void *. "];return t;}
    char c=*(*cursor)++;
    switch(c) {
        case 'v':t.base=@"void";break;
        case 'c':t.base=@"signed char";t.minimumByteSize=sizeof(signed char);break;case 'C':t.base=@"unsigned char";t.minimumByteSize=sizeof(unsigned char);break;
        case 's':t.base=@"short";t.minimumByteSize=sizeof(short);break;case 'S':t.base=@"unsigned short";t.minimumByteSize=sizeof(unsigned short);break;
        case 'i':t.base=@"int";t.minimumByteSize=sizeof(int);break;case 'I':t.base=@"unsigned int";t.minimumByteSize=sizeof(unsigned int);break;
        case 'l':t.base=@"long";t.minimumByteSize=sizeof(long);break;case 'L':t.base=@"unsigned long";t.minimumByteSize=sizeof(unsigned long);break;
        case 'q':t.base=@"long long";t.minimumByteSize=sizeof(long long);break;case 'Q':t.base=@"unsigned long long";t.minimumByteSize=sizeof(unsigned long long);break;
        case 't':t.base=@"__int128";t.minimumByteSize=sizeof(__int128);break;case 'T':t.base=@"unsigned __int128";t.minimumByteSize=sizeof(unsigned __int128);break;
        case 'f':t.base=@"float";t.minimumByteSize=sizeof(float);break;case 'd':t.base=@"double";t.minimumByteSize=sizeof(double);break;case 'D':t.base=@"long double";t.minimumByteSize=sizeof(long double);break;
        case 'B':t.base=@"BOOL";t.minimumByteSize=sizeof(BOOL);break;case '#':t.base=@"Class";t.objectType=YES;break;case ':':t.base=@"SEL";break;
        case '*':t.base=@"char *";break;
        case '@': {
            t.objectType=YES;
            t.base=@"id";
            if(*cursor<end && **cursor=='?'){(*cursor)++;t.base=@"id /* block; runtime encoding omits its signature */";break;}
            const char *nameStart=*cursor;NSString *s=[self quoted:cursor end:end];
            // In a labelled aggregate, plain id is only '@'. The following
            // quote can instead name the next field. A real object name is
            // followed by another field label or the aggregate's closing tag.
            if(fieldValue && *cursor>nameStart && *cursor<end && **cursor!='"' && **cursor!='}' && **cursor!=')'){
                *cursor=nameStart;s=@"";
            }
            NSArray *parts=[s componentsSeparatedByString:@"<"];
            NSString *cls=parts.firstObject;
            NSMutableArray *protocols=[NSMutableArray array];
            for(NSUInteger i=1;i<parts.count;i++){
                NSString *part=parts[i];NSRange close=[part rangeOfString:@">"];
                if(close.location==NSNotFound){[self warn:@"Unterminated object protocol qualifier; omitted its incomplete group."];continue;}
                if(NSMaxRange(close)!=part.length)[self warn:@"Trailing text after an object protocol qualifier was ignored."];
                NSString *p=[part substringToIndex:close.location];
                if(!p.length)[self warn:@"Empty object protocol qualifier was omitted."];
                for(NSString *v in [p componentsSeparatedByString:@","]){
                    if(HDDeclarationIdentifier(v)){if(![protocols containsObject:v])[protocols addObject:v];[self.protocols addObject:v];}
                    else if(v.length)[self warn:[NSString stringWithFormat:@"Protocol type name '%@' is not a declaration identifier; omitted.",HDComment(v)]];
                    else if(p.length)[self warn:@"Empty object protocol name was omitted."];
                }
            }
            NSString *adopt=protocols.count?[NSString stringWithFormat:@"<%@>",[protocols componentsJoinedByString:@", "]]:@"";
            if(HDClassIdentifier(cls)){[self.classes addObject:cls];t.base=[NSString stringWithFormat:@"%@%@ *",cls,adopt];}
            else {
                t.base=[@"id" stringByAppendingString:adopt];
                if(cls.length)[self warn:[NSString stringWithFormat:@"Object type name '%@' cannot be declared as a class in the generated header; represented as id.",HDComment(cls)]];
            }
            break;
        }
        case '^': {
            if(*cursor>=end){[self warn:@"Pointer encoding has no pointee; represented as void *. "];break;}
            // Clang encodes a function pointee as '?', omitting its signature. The '^'
            // already supplies its pointer layer; wrapping the generic unknown
            // void-pointer fallback would incorrectly turn every callback into **.
            if(**cursor=='?'){(*cursor)++;t.base=@"void * /* function pointer; runtime encoding omits its signature */";break;}
            const char *start=*cursor;
            HDType *pointee=[self parse:cursor end:end depth:depth+1 fieldValue:fieldValue];
            if([pointee.kind isEqualToString:@"bitfield"]){[self warn:@"Pointer encoding refers to a bitfield; represented as void *. "];break;}
            // Foundation declares typedef struct _NSZone NSZone. Keep this known
            // opaque pointer's identity so NSCopying matches the SDK signature.
            size_t parsed=(size_t)(*cursor-start);
            if(((parsed==9 && memcmp(start,"{_NSZone}",9)==0) || (parsed==10 && memcmp(start,"{_NSZone=}",10)==0)) && [pointee.aggregateTag isEqualToString:@"HD__NSZone"]){
                pointee.base=@"NSZone";pointee.aggregateTag=nil;
            }
            // ARC rejects pointers to ownership-unqualified object storage in
            // ivars/fields/results, and infers autoreleasing for parameters.
            // Runtime encodings erase that ownership. Use an explicit annotated
            // fallback on the object slot, also inside a pointee array. Class
            // already has implicit unsafe ownership under ARC.
            HDType *storage=pointee;
            while([storage.kind isEqualToString:@"array"])storage=storage.child;
            if(storage.objectType && ![storage.base isEqualToString:@"Class"] && ![storage.base isEqualToString:@"const Class"]){
                storage.base=[storage.base stringByAppendingString:@" __unsafe_unretained /* ARC ownership unavailable */"];
                [self warn:@"Object storage pointer encoding omits ARC ownership; used __unsafe_unretained."];
            }
            t.kind=@"pointer";t.child=pointee;break;
        }
        case 'A': {
            HDType *value=[self parse:cursor end:end depth:depth+1 fieldValue:fieldValue];
            // C11 atomic values cannot contain arrays, void, another atomic
            // or a top-level qualified type. Preserve a declarable fallback for
            // such metadata instead of silently removing its atomic identity.
            // 'r*' denotes a pointer to const char, rather than a const pointer.
            BOOL qualifiedValue=[value.base hasPrefix:@"const "] && ![value.base containsString:@"*"];
            if(value.isVoid || [value.kind isEqualToString:@"array"] || [value.kind isEqualToString:@"bitfield"] || [value.kind isEqualToString:@"atomic"] || qualifiedValue){
                [self warn:@"Invalid atomic value type; represented as void *. "];break;
            }
            t.kind=@"atomic";t.child=value;t.minimumByteSize=value.minimumByteSize;t.base=[NSString stringWithFormat:@"_Atomic(%@)",value.abstractType];break;
        }
        case '[': {
            BOOL overflow=NO;const char *digits=*cursor;
            NSUInteger count=[self number:cursor end:end limit:1048576 overflow:&overflow];
            BOOL hasCount=*cursor>digits;
            // The array's ']' separates its element from the next field label.
            HDType *element=[self parse:cursor end:end depth:depth+1 fieldValue:NO];
            BOOL closed=*cursor<end && **cursor==']';
            if(closed)(*cursor)++;
            else {*cursor=end;[self warn:@"Unterminated array encoding; represented as void *. "];}
            if(!hasCount || !count || overflow){[self warn:@"Missing, zero, or oversized array count; represented as void *. "];break;}
            if(!closed)break;
            if([element.kind isEqualToString:@"bitfield"] || element.isVoid){
                [self warn:@"Invalid array element type; represented as void *. "];break;
            }
            // A per-dimension count limit cannot bound nested arrays. Clang's
            // ConstantArrayType caps addressing at 61 bits on these 64-bit
            // targets. Reject only a size already proven too large by this
            // lower bound, before multiplication can wrap. Pointer layers
            // reset it to sizeof(void *); aggregate layouts are not guessed.
            const uint64_t maximumArrayBytes=(UINT64_C(1)<<61)-1;
            if(element.minimumByteSize && count>maximumArrayBytes/element.minimumByteSize){
                t.base=@"void * /* array size exceeds Clang limit */";
                [self warn:@"Array dimensions exceed Clang's 61-bit byte-size limit; represented as void *."];break;
            }
            t.kind=@"array";t.child=element;t.count=count;t.minimumByteSize=count*element.minimumByteSize;break;
        }
        case 'b': {
            BOOL overflow=NO;const char *digits=*cursor;
            NSUInteger bits=[self number:cursor end:end limit:64 overflow:&overflow];
            if(*cursor>digits && !overflow){t.kind=@"bitfield";t.count=bits;}else{t.base=@"unsigned long long /* unsupported bitfield width */";[self warn:@"Invalid or oversized bitfield width."];}break;
        }
        case '{':case '(': {
            const char *start=*cursor-1;char close=c=='{'?'}':')';const char *tagStart=*cursor;
            while(*cursor<end && **cursor!='=' && **cursor!=close)(*cursor)++;
            NSString *raw=[[NSString alloc] initWithBytes:tagStart length:(NSUInteger)(*cursor-tagStart) encoding:NSUTF8StringEncoding]?:@"";
            NSString *tag=nil;
            // Keep named structs, named unions and anonymous layouts in distinct
            // namespaces. A suffix could alias a real tag such as Choice_Union.
            if(HDIdentifier(raw))tag=[(c=='{'?@"HD_":@"HDUnion_") stringByAppendingString:raw];
            else {
                uint64_t hash=14695981039346656037ull;const char *p=start;unsigned nesting=0;BOOL quoted=NO;
                do{
                    hash^=(uint8_t)*p;hash*=1099511628211ull;
                    // Field labels/object names can contain bracket bytes. Hash
                    // their contents, but only unquoted delimiters bound a type.
                    if(*p=='"')quoted=!quoted;
                    else if(!quoted){if(*p==c)nesting++;else if(*p==close && nesting)nesting--;}
                    p++;
                }while(p<end && nesting);
                tag=[NSString stringWithFormat:@"%@%016llx",c=='{'?@"HDAnonymous_":@"HDAnonymousUnion_",(unsigned long long)hash];
            }
            NSString *kind=c=='{'?@"struct":@"union";
            // C tags have their own namespace; typedef aliases would share the
            // ordinary namespace with a real ObjC class named e.g. HD_Point.
            // Always spell the tag kind, including nested/atomic/pointer uses,
            // so discovering that class later cannot invalidate prior bodies.
            self.tags[tag]=kind;t.base=[NSString stringWithFormat:@"%@ %@",kind,tag];t.aggregateTag=tag;t.minimumByteSize=0;
            if(*cursor<end && **cursor=='='){
                (*cursor)++;NSMutableArray *fields=[NSMutableArray array];NSUInteger i=0;
                while(*cursor<end && **cursor!=close && i<4096){
                    const char *before=*cursor;BOOL labelled=**cursor=='"';NSString *label=[self quoted:cursor end:end];
                    if(!HDIdentifier(label))label=[NSString stringWithFormat:@"field%lu",(unsigned long)i];
                    // Runtime metadata may repeat labels. Field indices keep declarations unique.
                    else label=[label stringByAppendingFormat:@"_%lu",(unsigned long)i];
                    HDType *field=[self parse:cursor end:end depth:depth+1 fieldValue:labelled];
                    if(field.isVoid){field.base=@"void * /* invalid void field */";[self warn:@"Invalid void aggregate field; represented as void *. "];}
                    [fields addObject:@{@"name":label,@"type":field}];i++;
                    if(*cursor<=before)break;
                }
                if(*cursor<end && **cursor==close){
                    NSMutableArray *declarations=[NSMutableArray array];
                    for(NSDictionary *field in fields)[declarations addObject:[field[@"type"] declaration:field[@"name"]]];
                    NSString *layout=[declarations componentsJoinedByString:@";\n"];
                    if(!self.definitions[tag]){self.definitions[tag]=fields;self.layouts[tag]=layout;[self.order addObject:tag];}
                    else if(![self.layouts[tag] isEqualToString:layout])[self warn:[NSString stringWithFormat:@"Conflicting layouts for %@; kept first complete layout.",tag]];
                }
            }
            if(*cursor<end && **cursor==close)(*cursor)++;else {
                [self warn:@"Unterminated aggregate encoding; represented as void *. "];*cursor=end;t.base=@"void * /* truncated aggregate */";t.aggregateTag=nil;t.minimumByteSize=sizeof(void *);
            }
            break;
        }
        case '?':t.base=@"void * /* unknown or function pointer */";break;
        default:[self warn:[NSString stringWithFormat:@"Unsupported type encoding byte 0x%02x.",(unsigned char)c]];break;
    }
    if(isComplex){
        // Clang supports integer complex types as well as floating-point ones.
        // Dropping 'j' halves their storage and changes ivar/aggregate layouts.
        if(strchr("cCsSiIlLqQfdD",c)){t.base=[t.base stringByAppendingString:@" _Complex"];t.minimumByteSize*=2;}
        else{t=[HDType new];[self warn:@"Invalid complex component type; represented as void *. "];}
    }
    if(isConst){
        // Clang emits the pointee's read-only qualifier before the outer '^'.
        // An array stores that qualifier on its element; preserve both cases.
        HDType *leaf=t;
        while([leaf.kind isEqualToString:@"pointer"] || [leaf.kind isEqualToString:@"array"])leaf=leaf.child;
        if(([leaf.kind isEqualToString:@"scalar"] || [leaf.kind isEqualToString:@"atomic"]) && ![leaf.base hasPrefix:@"const "])leaf.base=[@"const " stringByAppendingString:leaf.base];
    }
    return t;
}
- (HDType *)decode:(const char *)encoding {
    if(!encoding){[self warn:@"Missing type encoding."];return [HDType new];}
    size_t n=strnlen(encoding,65536);
    if(n==65536){[self warn:@"Type encoding exceeds 64 KiB."];return [HDType new];}
    const char *p=encoding;HDType *type=[self parse:&p end:encoding+n depth:0 fieldValue:NO];
    if(p!=encoding+n)[self warn:@"Trailing bytes after a type encoding were ignored."];
    // Runtime ivars/properties need complete value layouts. Pointer references to
    // opaque aggregates are legal, while a direct/array value cannot be declared.
    NSString *dependency=[self valueDependency:type];
    if(dependency && !self.definitions[dependency]){
        [self warn:[NSString stringWithFormat:@"Opaque aggregate %@ used by value; represented as void *.",dependency]];
        type=[HDType new];type.base=[NSString stringWithFormat:@"void * /* opaque aggregate %@ */",dependency];
    }
    return type;
}
- (NSArray<HDType *> *)decodeMethod:(const char *)encoding {
    size_t length=encoding?strnlen(encoding,65536):0;
    if(!length || length==65536){[self warn:@"Missing or oversized method encoding."];return @[];}
    const char *cursor=encoding,*end=encoding+length;
    NSMutableArray<HDType *> *types=[NSMutableArray array];
    while(cursor<end && types.count<259){
        const char *before=cursor;[types addObject:[self parse:&cursor end:end depth:0 fieldValue:NO]];
        if(cursor<=before){[self warn:@"Method type parser made no progress."];return @[];}
        // Frame size and signed register/stack offsets are not part of a type.
        if(cursor<end && (*cursor=='+' || *cursor=='-'))cursor++;
        while(cursor<end && *cursor>='0' && *cursor<='9')cursor++;
    }
    if(cursor!=end){[self warn:@"Method argument limit exceeded."];return @[];}
    for(NSUInteger i=0;i<types.count;i++){
        HDType *type=types[i];BOOL arrayReturn=i==0 && [type.kind isEqualToString:@"array"];
        BOOL voidArgument=i>=3 && type.isVoid;
        if(i>=3 && [type.kind isEqualToString:@"array"]){
            // Clang preserves constant array parameter bounds in the encoding,
            // but not element ownership. ARC rejects unqualified object arrays
            // in parameter declarations before their usual pointer adjustment.
            HDType *element=type.child;
            while([element.kind isEqualToString:@"array"])element=element.child;
            if(element.objectType){
                element.base=[element.base stringByAppendingString:@" __unsafe_unretained /* ARC ownership unavailable */"];
                [self warn:@"Object array parameter encoding omits ARC ownership; used __unsafe_unretained."];
            }
        }
        // Prototypes may name an incomplete aggregate, but constructing an
        // atomic or array type still requires a complete underlying layout.
        NSString *dependency=[self valueDependency:type requireComplete:NO];
        BOOL incomplete=dependency && !self.definitions[dependency];
        if(arrayReturn || voidArgument || incomplete){
            NSString *reason=arrayReturn?@"invalid array return type":(voidArgument?@"invalid void argument type":@"incomplete constructed method type");
            HDType *fallback=[HDType new];fallback.base=[NSString stringWithFormat:@"void * /* %@ */",reason];types[i]=fallback;
            [self warn:[NSString stringWithFormat:@"Method has an %@; represented as void *.",reason]];
        }
    }
    return types;
}
- (NSString *)structureHeader {
    // The generated image may be Foundation itself. Importing its umbrella
    // would define the very classes being dumped (NSString, NSProxy, ...).
    // Decoded declarations need only runtime primitives and NSZone's opaque tag.
    // ARC rejects passing/returning a union with nontrivial object ownership,
    // including a nested struct or object array. Encodings erase that ownership;
    // use the same explicit storage fallback throughout its by-value members.
    [self prepareUnionStorage];
    NSMutableString *out=[NSMutableString stringWithString:@"// Generated by HeaderDump. Explicit struct/union tags keep aggregates separate from ObjC class names and SDK typedefs.\n#pragma once\n#import <objc/objc.h>\ntypedef struct _NSZone NSZone;\n\n"];
    for(NSString *name in [self.classes.allObjects sortedArrayUsingSelector:@selector(compare:)]){[self checkpoint];[out appendFormat:@"@class %@;\n",name];}
    for(NSString *name in [self.protocols.allObjects sortedArrayUsingSelector:@selector(compare:)]){[self checkpoint];[out appendFormat:@"@protocol %@;\n",name];}
    for(NSString *tag in [self.tags.allKeys sortedArrayUsingSelector:@selector(compare:)]){[self checkpoint];[out appendFormat:@"%@ %@;\n",self.tags[tag],tag];}
    [out appendString:@"\n"];
    NSMutableSet *visiting=[NSMutableSet set],*emitted=[NSMutableSet set];
    for(NSString *tag in self.order)[self emitAggregate:tag output:out visiting:visiting emitted:emitted depth:0];
    return out;
}
- (void)prepareUnionStorage {
    NSMutableArray<NSString *> *pending=[NSMutableArray array];NSMutableSet *seen=[NSMutableSet set];
    for(NSString *tag in [self.tags.allKeys sortedArrayUsingSelector:@selector(compare:)]){
        [self checkpoint];
        if([self.tags[tag] isEqualToString:@"union"]){[pending addObject:tag];[seen addObject:tag];}
    }
    // A worklist visits each aggregate once without recursive stack growth,
    // even when metadata definitions have cycles or arrive in separate encodings.
    while(pending.count){
        [self checkpoint];
        NSString *tag=pending.lastObject;[pending removeLastObject];
        for(NSDictionary *field in self.definitions[tag]){
            [self checkpoint];
            HDType *type=field[@"type"];
            while([type.kind isEqualToString:@"array"])type=type.child;
            if(type.objectType && ![type.base isEqualToString:@"Class"] && ![type.base isEqualToString:@"const Class"]){
                if(![type.base containsString:@"/* ARC ownership unavailable */"]){
                    type.base=[type.base stringByAppendingString:@" __unsafe_unretained /* ARC ownership unavailable */"];
                    [self warn:@"Union object field encoding omits ARC ownership; used __unsafe_unretained for the union's by-value storage."];
                }
            }else if(type.aggregateTag && ![seen containsObject:type.aggregateTag]){
                [seen addObject:type.aggregateTag];[pending addObject:type.aggregateTag];
            }
            // Ordinary pointers refer to another aggregate without containing
            // its ownership. Atomic storage has its own type.
        }
    }
}
// A pointer's immediate pointee may be opaque, but constructing an array or an
// atomic type requires a complete element/value even behind that pointer.
- (NSString *)valueDependency:(HDType *)type requireComplete:(BOOL)complete {
    if([type.kind isEqualToString:@"pointer"])return [self valueDependency:type.child requireComplete:NO];
    if([type.kind isEqualToString:@"array"] || [type.kind isEqualToString:@"atomic"])return [self valueDependency:type.child requireComplete:YES];
    return complete?type.aggregateTag:nil;
}
- (NSString *)valueDependency:(HDType *)type {
    return [self valueDependency:type requireComplete:YES];
}
- (void)emitAggregate:(NSString *)tag output:(NSMutableString *)out visiting:(NSMutableSet *)visiting emitted:(NSMutableSet *)emitted depth:(NSUInteger)depth {
    [self checkpoint];
    if([emitted containsObject:tag] || !self.definitions[tag])return;
    [visiting addObject:tag];NSMutableArray *declarations=[NSMutableArray array];
    for(NSDictionary *field in self.definitions[tag]){
        [self checkpoint];
        HDType *type=field[@"type"];NSString *name=field[@"name"],*dependency=[self valueDependency:type];
        NSString *reason=nil;
        if(dependency){
            if(!self.definitions[dependency])reason=@"opaque aggregate has no complete layout";
            else if([visiting containsObject:dependency])reason=@"aggregate has a recursive value dependency";
            else if(depth>=64)reason=@"aggregate value dependency depth exceeds 64";
            else [self emitAggregate:dependency output:out visiting:visiting emitted:emitted depth:depth+1];
        }
        if(reason){
            [self warn:[NSString stringWithFormat:@"%@.%@: %@ (%@); represented as void *.",tag,name,reason,dependency]];
            [declarations addObject:[NSString stringWithFormat:@"    void * %@; /* %@: %@ */",name,reason,HDComment(dependency)]];
        }else [declarations addObject:[NSString stringWithFormat:@"    %@;",[type declaration:name]]];
    }
    [out appendFormat:@"%@ %@ {\n%@\n};\n",self.tags[tag],tag,[declarations componentsJoinedByString:@"\n"]];
    [visiting removeObject:tag];[emitted addObject:tag];
}
@end
