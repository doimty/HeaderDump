#import <Foundation/Foundation.h>
#import "HDTypeDecoder.h"
#include <stdio.h>
#include <string.h>

static NSUInteger failures;
static void HDCheck(BOOL condition,NSString *message) {
    if(!condition){fprintf(stderr,"FAIL %s\n",message.UTF8String);failures++;}
}
static void HDExpect(const char *encoding,NSString *declaration) {
    HDTypeDecoder *decoder=[HDTypeDecoder new];
    NSString *actual=[[decoder decode:encoding] declaration:@"value"];
    HDCheck([actual isEqualToString:declaration],[NSString stringWithFormat:@"%s: %@ (expected %@)",encoding,actual,declaration]);
    HDCheck(decoder.warnings.count==0,[NSString stringWithFormat:@"Unexpected warning for %s",encoding]);
}
int main(int argc,const char *argv[]) {
    @autoreleasepool {
        HDExpect("i",@"int value");
        HDExpect("t",@"__int128 value");
        HDExpect("T",@"unsigned __int128 value");
        HDExpect("^T",@"unsigned __int128 *value");
        HDExpect("r^i",@"const int *value");
        HDExpect("r^[3i]",@"const int (*value)[3]");
        HDExpect("r[3i]",@"const int value[3]");
        HDExpect("r^ri",@"const int *value");
        HDExpect("^rv",@"const void *value");
        HDExpect("[3^i]",@"int *value[3]");
        HDExpect("^[3i]",@"int (*value)[3]");
        HDExpect("b7",@"unsigned int value : 7");
        HDExpect("b0",@"unsigned int : 0");
        HDExpect("jd",@"double _Complex value");
        HDExpect("ji",@"int _Complex value");
        HDExpect("jQ",@"unsigned long long _Complex value");
        HDExpect("^rji",@"const int _Complex *value");
        HDExpect("Ai",@"_Atomic(int) value");
        HDExpect("^Ai",@"_Atomic(int) *value");
        HDExpect("A^i",@"_Atomic(int *) value");
        HDExpect("rAi",@"const _Atomic(int) value");
        HDExpect("Ar*",@"_Atomic(const char *) value");
        HDExpect("A@",@"_Atomic(id) value");
        HDExpect("@",@"id value");
        HDExpect("[3@]",@"id value[3]");
        HDExpect("^#",@"Class *value");
        HDExpect("@?",@"id /* block; runtime encoding omits its signature */ value");
        HDExpect("^?",@"void * /* function pointer; runtime encoding omits its signature */ value");
        HDExpect("^^?",@"void * /* function pointer; runtime encoding omits its signature */ *value");
        HDExpect("[2^?]",@"void * /* function pointer; runtime encoding omits its signature */ value[2]");
        HDExpect("@\"NSString<NSCopying>\"",@"NSString<NSCopying> * value");
        HDExpect("@\"NSObject<NSCopying><NSCopying>\"",@"NSObject<NSCopying> * value");
        HDExpect("^{_NSZone}",@"NSZone *value");
        HDExpect("^{_NSZone=}",@"NSZone *value");
        HDExpect("^^{_NSZone=}",@"NSZone **value");

        // Each dimension is below the existing count limit. Their product
        // still has to fit Clang's 61-bit array byte-size limit.
        HDExpect("[1048576[1048576[1048576c]]]",@"signed char value[1048576][1048576][1048576]");
        HDExpect("[1048576[1048576[524287i]]]",@"int value[1048576][1048576][524287]");
        HDExpect("[1048576^[1048576[1048576i]]]",@"int (*value[1048576])[1048576][1048576]");
        NSDictionary<NSString *,NSString *> *oversizedArrays=@{
            @"[1048576[1048576[1048576i]]]":@"void * /* array size exceeds Clang limit */ value",
            @"[1048576[1048576[1048576t]]]":@"void * /* array size exceeds Clang limit */ value",
            @"[1048576[1048576[1048576jc]]]":@"void * /* array size exceeds Clang limit */ value",
            @"[1048576[1048576[262144^v]]]":@"void * /* array size exceeds Clang limit */ value",
            @"[1048576[1048576[524288Ai]]]":@"void * /* array size exceeds Clang limit */ value",
            @"^[1048576[1048576[1048576i]]]":@"void * /* array size exceeds Clang limit */ *value",
            @"[2[1048576[1048576[1048576i]]]]":@"void * /* array size exceeds Clang limit */ value[2]"
        };
        for(NSString *encoding in oversizedArrays){
            HDTypeDecoder *arrays=[HDTypeDecoder new];HDType *type=[arrays decode:encoding.UTF8String];
            HDCheck([[type declaration:@"value"] isEqualToString:oversizedArrays[encoding]],@"Oversized nested arrays recover at the offending dimension, retaining surrounding pointers and arrays");
            HDCheck(arrays.warnings.count==1 && [arrays.warnings[0] containsString:@"61-bit byte-size limit"],@"An impossible array size has one explicit diagnostic");
        }
        NSDictionary<NSString *,NSString *> *objectStorage=@{
            @"^@":@"id __unsafe_unretained /* ARC ownership unavailable */ *value",
            @"^^@":@"id __unsafe_unretained /* ARC ownership unavailable */ **value",
            @"[2^@]":@"id __unsafe_unretained /* ARC ownership unavailable */ *value[2]",
            @"^[3@]":@"id __unsafe_unretained /* ARC ownership unavailable */ (*value)[3]",
            @"^@\"NSString\"":@"NSString * __unsafe_unretained /* ARC ownership unavailable */ *value",
            @"^^@\"NSObject<NSCopying>\"":@"NSObject<NSCopying> * __unsafe_unretained /* ARC ownership unavailable */ **value",
            @"^@?":@"id /* block; runtime encoding omits its signature */ __unsafe_unretained /* ARC ownership unavailable */ *value"
        };
        for(NSString *encoding in objectStorage){
            HDTypeDecoder *storageDecoder=[HDTypeDecoder new];
            HDCheck([[[storageDecoder decode:encoding.UTF8String] declaration:@"value"] isEqualToString:objectStorage[encoding]],@"Object storage pointer keeps its layers and an explicit ownership fallback");
            HDCheck(storageDecoder.warnings.count==1 && [storageDecoder.warnings[0] containsString:@"ARC ownership"],@"Unavailable storage ownership is reported once through nested pointers and arrays");
        }

        HDTypeDecoder *decoder=[HDTypeDecoder new];
        NSArray<HDType *> *method=[decoder decodeMethod:"v32@0:8r^i16@?24"];
        HDCheck(method.count==5,@"Method frame/argument offsets are ignored");
        if(method.count==5){
            HDCheck([method[0].abstractType isEqualToString:@"void"],@"Method result");
            HDCheck([method[3].abstractType isEqualToString:@"const int *"],@"Method pointer argument");
        }
        NSArray<HDType *> *registers=[decoder decodeMethod:"i24@0:8i+16"];
        HDCheck(registers.count==4,@"Signed register offsets");
        NSDictionary<NSString *,NSString *> *arrayParameters=@{
            @"v@:[3@]":@"id __unsafe_unretained /* ARC ownership unavailable */ values[3]",
            @"v@:[2[3@]]":@"id __unsafe_unretained /* ARC ownership unavailable */ values[2][3]",
            @"v@:[3#]":@"Class __unsafe_unretained /* ARC ownership unavailable */ values[3]",
            @"v@:[3@\"NSObject\"]":@"NSObject * __unsafe_unretained /* ARC ownership unavailable */ values[3]"
        };
        for(NSString *encoding in arrayParameters){
            HDTypeDecoder *arrays=[HDTypeDecoder new];NSArray<HDType *> *types=[arrays decodeMethod:encoding.UTF8String];
            HDCheck(types.count==4 && [[types[3] declaration:@"values"] isEqualToString:arrayParameters[encoding]],@"Object array parameters preserve their bounds with explicit ARC ownership");
            HDCheck(arrays.warnings.count==1 && [arrays.warnings[0] containsString:@"Object array parameter"],@"Array parameter ownership fallback reports its erased metadata");
        }
        HDTypeDecoder *scalarArrayDecoder=[HDTypeDecoder new];NSArray<HDType *> *scalarArray=[scalarArrayDecoder decodeMethod:"v@:[3i]"];
        HDCheck(scalarArray.count==4 && [[scalarArray[3] declaration:@"values"] isEqualToString:@"int values[3]"] && scalarArrayDecoder.warnings.count==0,@"Non-object array parameters do not acquire ownership qualifiers");
        HDTypeDecoder *invalidMethod=[HDTypeDecoder new];
        NSArray<HDType *> *invalidReturn=[invalidMethod decodeMethod:"[3i]@:"];
        HDCheck(invalidReturn.count==3 && [invalidReturn[0].abstractType isEqualToString:@"void * /* invalid array return type */"],@"Array method return is replaced with a declarable type");
        NSArray<HDType *> *invalidVoid=[invalidMethod decodeMethod:"v@:v"];
        HDCheck(invalidVoid.count==4 && [invalidVoid[3].abstractType isEqualToString:@"void * /* invalid void argument type */"] && invalidMethod.warnings.count==2,@"Void method argument retains its slot with an explicit warning");
        NSArray<HDType *> *invalidConstVoid=[invalidMethod decodeMethod:"v@:rv"];
        HDCheck(invalidConstVoid.count==4 && [invalidConstVoid[3].abstractType isEqualToString:@"void * /* invalid void argument type */"],@"Qualified void remains an invalid argument");
        NSArray<HDType *> *invalidAtomicMethod=[invalidMethod decodeMethod:"^A{Missing}@:A{Missing}"];
        HDCheck(invalidAtomicMethod.count==4 && [invalidAtomicMethod[0].abstractType isEqualToString:@"void * /* incomplete constructed method type */"] && [invalidAtomicMethod[3].abstractType isEqualToString:@"void * /* incomplete constructed method type */"],@"Method prototypes cannot construct atomic types around an incomplete aggregate");
        NSArray<HDType *> *oversizedArrayMethod=[invalidMethod decodeMethod:"^[1048576[1048576[1048576i]]]@:[1048576[1048576[1048576i]]]i"];
        HDCheck(oversizedArrayMethod.count==5 && [oversizedArrayMethod[0].abstractType isEqualToString:@"void * /* array size exceeds Clang limit */ *"] && [oversizedArrayMethod[3].abstractType isEqualToString:@"void * /* array size exceeds Clang limit */"] && [oversizedArrayMethod[4].abstractType isEqualToString:@"int"],@"Oversized result pointees and adjusted array parameters recover without losing the next method argument");

        NSString *aggregate=@"{Pair=\"origin\"{Point=dd}\"samples\"[3f]\"flags\"b3\"next\"^{Pair}}";
        HDType *pair=[decoder decode:aggregate.UTF8String];
        NSString *header=decoder.structureHeader;
        HDCheck([[pair declaration:@"pair"] isEqualToString:@"struct HD_Pair pair"],@"Named struct declaration uses the separate tag namespace");
        NSRange point=[header rangeOfString:@"struct HD_Point {"],outer=[header rangeOfString:@"struct HD_Pair {"];
        HDCheck(point.location!=NSNotFound && outer.location!=NSNotFound && point.location<outer.location,@"Nested value structs are defined before their owner");
        HDCheck([header containsString:@"struct HD_Pair *next_3;"],@"Recursive pointers use a forward declaration");
        [decoder decode:"{WideIntegers=tT[2T]}"];
        HDCheck([decoder.structureHeader containsString:@"__int128 field0;"] && [decoder.structureHeader containsString:@"unsigned __int128 field2[2];"],@"128-bit integers keep their scalar width in aggregate fields and arrays");
        [decoder decode:"{ComplexIntegers=jc[2jQ]}"];
        HDCheck([decoder.structureHeader containsString:@"signed char _Complex field0;"] && [decoder.structureHeader containsString:@"unsigned long long _Complex field1[2];"],@"Integer complex fields and arrays preserve both components");
        [decoder decode:"{Aligned=cb0i}"];
        HDCheck([decoder.structureHeader containsString:@"unsigned int : 0;"],@"Zero-width bitfield remains an unnamed alignment barrier");
        HDCheck(![decoder.structureHeader containsString:@"unsigned int field1 : 0;"],@"Zero-width bitfield cannot use an invented field name");
        [decoder decode:"{AtomicOwner=A{AtomicValue}}"];
        [decoder decode:"{AtomicValue=ii}"];
        header=decoder.structureHeader;
        NSRange atomicValue=[header rangeOfString:@"struct HD_AtomicValue {"],atomicOwner=[header rangeOfString:@"struct HD_AtomicOwner {"];
        HDCheck(atomicValue.location!=NSNotFound && atomicOwner.location!=NSNotFound && atomicValue.location<atomicOwner.location && [header containsString:@"_Atomic(struct HD_AtomicValue) field0;"],@"Atomic aggregate requires its complete value layout before its owner");
        [decoder decode:"{AtomicPointerOwner=^A{AtomicPointerValue}}"];
        [decoder decode:"{AtomicPointerValue=ii}"];
        header=decoder.structureHeader;
        NSRange atomicPointerValue=[header rangeOfString:@"struct HD_AtomicPointerValue {"],atomicPointerOwner=[header rangeOfString:@"struct HD_AtomicPointerOwner {"];
        HDCheck(atomicPointerValue.location!=NSNotFound && atomicPointerOwner.location!=NSNotFound && atomicPointerValue.location<atomicPointerOwner.location && [header containsString:@"_Atomic(struct HD_AtomicPointerValue) *field0;"],@"Pointer to an atomic aggregate still requires a complete atomic value layout");
        [decoder decode:"{ArrayPointerOwner=^[2{ArrayPointerValue}]}"];
        [decoder decode:"{ArrayPointerValue=i}"];
        header=decoder.structureHeader;
        NSRange arrayPointerValue=[header rangeOfString:@"struct HD_ArrayPointerValue {"],arrayPointerOwner=[header rangeOfString:@"struct HD_ArrayPointerOwner {"];
        HDCheck(arrayPointerValue.location!=NSNotFound && arrayPointerOwner.location!=NSNotFound && arrayPointerValue.location<arrayPointerOwner.location && [header containsString:@"struct HD_ArrayPointerValue (*field0)[2];"],@"Pointer to an array also requires its complete element layout");
        [decoder decode:"{AtomicPointerCycle=^A{AtomicPointerCycle}}"];
        HDCheck([decoder.structureHeader containsString:@"void * field0; /* aggregate has a recursive value dependency: HD_AtomicPointerCycle"],@"Atomic pointer cannot conceal an impossible recursive value layout");
        HDType *anonymous=[decoder decode:"{?=i^v}"];
        HDCheck([anonymous.aggregateTag hasPrefix:@"HDAnonymous_"] && [anonymous.base hasPrefix:@"struct HDAnonymous_"],@"Anonymous aggregate uses an explicit struct tag");
        HDCheck([anonymous.base isEqualToString:[decoder decode:"{?=i^v}"].base],@"Anonymous aggregate naming is stable");
        HDType *quotedStructInt=[decoder decode:"{?=\"}\"i}"],*quotedStructDouble=[decoder decode:"{?=\"}\"d}"];
        HDType *quotedUnionInt=[decoder decode:"(?=\")\"i)"],*quotedUnionDouble=[decoder decode:"(?=\")\"d)"];
        HDCheck(![quotedStructInt.base isEqualToString:quotedStructDouble.base] && ![quotedUnionInt.base isEqualToString:quotedUnionDouble.base],@"Quoted closing delimiters cannot truncate anonymous type identity before the field type");
        header=decoder.structureHeader;
        HDCheck([header containsString:[NSString stringWithFormat:@"struct %@ {\n    int field0;",quotedStructInt.aggregateTag]] && [header containsString:[NSString stringWithFormat:@"struct %@ {\n    double field0;",quotedStructDouble.aggregateTag]] && [header containsString:[NSString stringWithFormat:@"union %@ {\n    int field0;",quotedUnionInt.aggregateTag]] && [header containsString:[NSString stringWithFormat:@"union %@ {\n    double field0;",quotedUnionDouble.aggregateTag]],@"Distinct anonymous layouts retain their own definitions after quoted-label recovery");
        HDType *quotedOpen=[decoder decode:"{?=\"{\"i}"];
        NSArray<HDType *> *quotedMethod=[decoder decodeMethod:"v@:{?=\"{\"i}i"];
        HDCheck(quotedMethod.count==5 && [quotedOpen.base isEqualToString:quotedMethod[3].base],@"A quoted opening delimiter cannot extend an anonymous parameter's identity into the next parameter");
        HDType *choice=[decoder decode:"(Choice=iq)"];
        HDType *namedCollision=[decoder decode:"{Choice_Union=ff}"];
        HDCheck(![choice.base isEqualToString:namedCollision.base],@"Union and real struct ending in _Union have distinct identities");
        HDCheck([decoder.structureHeader containsString:@"union HDUnion_Choice {"] && [decoder.structureHeader containsString:@"struct HD_Choice_Union {"],@"Both layouts survive without overwriting their tag kind");
        HDType *sameNameStruct=[decoder decode:"{Choice=d}"];
        HDCheck(![choice.base isEqualToString:sameNameStruct.base],@"Struct/union tags from different source units stay distinct");
        HDType *objectUnion=[decoder decode:"(ObjectChoice=\"named\"@\"NSString\"\"block\"@?\"objects\"[2@]\"class\"#\"payload\"{UnionPayload=\"value\"@}\"object\"@\"pointer\"^{UnionPointerOnly=\"value\"@})"];
        header=decoder.structureHeader;
        HDCheck([header containsString:@"id __unsafe_unretained /* ARC ownership unavailable */ object_5;"] && [header containsString:@"NSString * __unsafe_unretained /* ARC ownership unavailable */ named_0;"] && [header containsString:@"id /* block; runtime encoding omits its signature */ __unsafe_unretained /* ARC ownership unavailable */ block_1;"] && [header containsString:@"id __unsafe_unretained /* ARC ownership unavailable */ objects_2[2];"],@"Union object, named object, block and array storage preserve declarable ownership fallbacks");
        HDCheck([header containsString:@"Class class_3;"] && [header containsString:@"struct HD_UnionPayload {\n    id __unsafe_unretained /* ARC ownership unavailable */ value_0;"] && [header containsString:@"struct HD_UnionPointerOnly {\n    id value_0;"],@"Union ownership recovery follows nested value aggregates but leaves Class and ordinary pointer-only aggregates alone");
        HDCheck([decoder.structureHeader isEqualToString:header],@"Repeated shared-header snapshots do not duplicate union ownership annotations");
        HDCheck([[decoder.warnings componentsJoinedByString:@"\n"] containsString:@"Union object field encoding omits ARC ownership"],@"Union storage recovery reports unavailable metadata");
        [decoder decode:"{ObjectFields=\"object\"@\"count\"i\"second\"@\"named\"@\"NSString\"\"qualified\"@\"<NSCopying>\"\"storage\"^@\"tail\"q}"];
        [decoder decode:"{ObjectContainers=\"objects\"[2@]\"atomicObject\"A@\"pointer\"^^@\"nested\"[2{ObjectElement=\"value\"@\"count\"i}]\"tail\"i\"last\"@\"NSObject\"}"];
        header=decoder.structureHeader;
        HDCheck([header containsString:@"struct HD_ObjectFields {\n    id object_0;\n    int count_1;\n    id second_2;\n    NSString * named_3;\n    id<NSCopying> qualified_4;\n    id __unsafe_unretained /* ARC ownership unavailable */ *storage_5;\n    long long tail_6;"],@"A plain id or object-storage pointer cannot consume the following field name as a class name");
        HDCheck([header containsString:@"id objects_0[2];\n    _Atomic(id) atomicObject_1;\n    id __unsafe_unretained /* ARC ownership unavailable */ **pointer_2;\n    struct HD_ObjectElement nested_3[2];\n    int tail_4;\n    NSObject * last_5;"] && [header containsString:@"struct HD_ObjectElement {\n    id value_0;\n    int count_1;"],@"Array delimiters, atomic/pointer leaves, nested fields and a final named object keep their quote boundaries");
        HDCheck(![decoder.classes containsObject:@"count"] && ![decoder.classes containsObject:@"pointer"] && ![decoder.classes containsObject:@"tail"] && ![decoder.classes containsObject:@"named"],@"Field labels never leak into object forward declarations");
        NSString *anonymousRaw=[@"Anonymous_" stringByAppendingString:[anonymous.aggregateTag substringFromIndex:@"HDAnonymous_".length]];
        HDType *anonymousCollision=[decoder decode:[NSString stringWithFormat:@"{%@=d}",anonymousRaw].UTF8String];
        HDCheck(![anonymous.base isEqualToString:anonymousCollision.base],@"A named tag cannot alias an anonymous layout's generated name");
        // ObjC classes and C tags can share a spelling. A typedef alias for
        // either aggregate would instead collide with these @class names,
        // even when the named object is only discovered after its value type.
        for(HDType *type in @[pair,choice,anonymous]){
            NSString *name=type.aggregateTag;
            HDType *object=[decoder decode:[NSString stringWithFormat:@"@\"%@\"",name].UTF8String];
            HDCheck([decoder.classes containsObject:name] && [[object declaration:@"object"] isEqualToString:[name stringByAppendingString:@" * object"]],@"A same-spelled class remains an ObjC object while the existing aggregate keeps its tag namespace");
        }
        [decoder decode:"@\"HD_ClassBeforeTag\""];
        HDType *lateTag=[decoder decode:"{ClassBeforeTag=i}"];
        HDCheck([[lateTag declaration:@"value"] isEqualToString:@"struct HD_ClassBeforeTag value"],@"Discovering the ObjC class first also leaves a declarable aggregate value");
        [decoder decode:"{TagClassOwner=^{Pair}[2{ClassBeforeTag}]A{Pair}(Choice)@\"HD_Pair\"}"];
        header=decoder.structureHeader;
        HDCheck([header containsString:@"@class HD_Pair;\n"] && [header containsString:@"struct HD_Pair;\n"] && ![header containsString:@"typedef struct HD_Pair "],@"Shared types keep both class and struct forward declarations without a conflicting typedef");
        HDCheck([header containsString:@"@class HDUnion_Choice;\n"] && [header containsString:@"union HDUnion_Choice;\n"] && ![header containsString:@"typedef union HDUnion_Choice "],@"Same-spelled union and ObjC class also retain separate declarations");
        HDCheck([header containsString:@"struct HD_TagClassOwner {\n    struct HD_Pair *field0;\n    struct HD_ClassBeforeTag field1[2];\n    _Atomic(struct HD_Pair) field2;\n    union HDUnion_Choice field3;\n    HD_Pair * field4;"],@"Nested pointer, array, atomic and union values use explicit tag kinds while the same-spelled object field remains a class");
        HDCheck([decoder.structureHeader isEqualToString:header],@"Repeated type snapshots preserve tag and class identities");
        [decoder decode:"@\"NSObject<NSCopying><NSSecureCoding>\""];
        HDCheck([decoder.classes containsObject:@"NSObject"] && [decoder.protocols containsObject:@"NSSecureCoding"],@"Object and protocol references");
        HDType *keywordObject=[decoder decode:"@\"int<return><NSCopying>\""];
        HDCheck([[keywordObject declaration:@"keywordObject"] isEqualToString:@"id<NSCopying> keywordObject"],@"Keyword class/protocol names use a declarable object fallback and retain valid adoptions");
        HDCheck(![decoder.classes containsObject:@"int"] && ![decoder.protocols containsObject:@"return"] && [decoder.warnings componentsJoinedByString:@"\n"].length>0,@"Keyword names cannot enter generated forward declarations");
        NSArray<NSString *> *contextMacros=@[@"__LINE__",@"__FILE__",@"__DATE__",@"__TIME__",@"__COUNTER__",@"__FLT_EVAL_METHOD__",@"__BASE_FILE__",@"__INCLUDE_LEVEL__",@"__TIMESTAMP__",@"__FILE_NAME__",@"__MODULE__"];
        NSMutableString *preambleDeclarations=[NSMutableString string];NSUInteger preambleIndex=0;
        for(NSString *name in [@[@"id",@"Class",@"SEL",@"IMP",@"BOOL",@"objc_objectptr_t",@"NSZone",@"bool",@"true",@"false",@"YES",@"NO",@"nil",@"Nil",@"__strong",@"__weak",@"__autoreleasing",@"__unsafe_unretained",@"__nonnull",@"__nullable",@"__null_unspecified"] arrayByAddingObjectsFromArray:contextMacros]){
            NSString *encoding=[NSString stringWithFormat:@"@\"%@<NSCopying>\"",name];
            HDType *type=[decoder decode:encoding.UTF8String];
            HDCheck(!HDClassIdentifier(name) && ![decoder.classes containsObject:name] && [[type declaration:@"value"] isEqualToString:@"id<NSCopying> value"],@"A generated preamble type or macro cannot become a conflicting class forward declaration; valid protocol qualification survives");
            [preambleDeclarations appendFormat:@"\nstruct HDPreambleObject%lu { %@; };\n",(unsigned long)preambleIndex++,[type declaration:@"value"]];
        }
        HDCheck(HDClassIdentifier(@"NSObject") && HDClassIdentifier(@"Protocol") && HDClassIdentifier(@"class") && !HDClassIdentifier(@"int"),@"Class validation retains ordinary runtime class names and the separate language-keyword rule");
        for(NSString *name in @[@"id",@"Class",@"SEL",@"IMP",@"BOOL",@"NSZone"])
            HDCheck(HDDeclarationIdentifier(name) && HDSelectorIdentifier(name),@"Class-only typedef conflicts do not reject property/ivar/selector identifiers in other namespaces");
        for(NSString *name in [@[@"bool",@"true",@"false",@"YES",@"NO",@"nil",@"Nil",@"__strong",@"__weak",@"__autoreleasing",@"__unsafe_unretained",@"__nonnull",@"__nullable",@"__null_unspecified"] arrayByAddingObjectsFromArray:contextMacros]){
            HDCheck(HDIdentifier(name) && !HDDeclarationIdentifier(name) && !HDSelectorIdentifier(name),@"Preamble macros cannot expand or rename a declaration, protocol, category or selector piece");
            HDType *macroProtocol=[decoder decode:[NSString stringWithFormat:@"@\"NSObject<%@><NSCopying>\"",name].UTF8String];
            HDCheck([[macroProtocol declaration:@"value"] isEqualToString:@"NSObject<NSCopying> * value"] && ![decoder.protocols containsObject:name],@"Object protocol qualifiers omit macro tokens while retaining valid protocol identities");
        }
        [decoder decode:"{YES=\"NO\"i\"nil\"i\"bool\"i}"];
        HDCheck([decoder.structureHeader containsString:@"struct HD_YES {\n    int NO_0;\n    int nil_1;\n    int bool_2;"],@"Prefixed aggregate tags and suffixed fields safely retain macro spellings");
        [decoder decode:"{__strong=\"__weak\"i\"__autoreleasing\"i\"__unsafe_unretained\"i}"];
        HDCheck([decoder.structureHeader containsString:@"struct HD___strong {\n    int __weak_0;\n    int __autoreleasing_1;\n    int __unsafe_unretained_2;"],@"Ownership-macro spellings remain safe after tag prefixes and field index suffixes");
        [decoder decode:"{__FILE__=\"__LINE__\"i\"__COUNTER__\"i}"];
        HDCheck([decoder.structureHeader containsString:@"struct HD___FILE__ {\n    int __LINE___0;\n    int __COUNTER___1;"],@"A context macro remains readable when its aggregate tag is prefixed or its field name is suffixed");
        HDCheck(HDClassIdentifier(@"__LINE___User") && HDDeclarationIdentifier(@"__FILE___0") && HDSelectorIdentifier(@"__COUNTER___User"),@"Context-macro filtering matches complete names without erasing similar ordinary identifiers");
        [decoder decode:"{int=\"return\"i}"];
        HDCheck([decoder.structureHeader containsString:@"struct HD_int {"] && [decoder.structureHeader containsString:@"int return_0;"],@"Prefixed aggregate tags and suffixed fields can retain source keyword labels");
        HDTypeDecoder *qualifiers=[HDTypeDecoder new];
        HDCheck([[[qualifiers decode:"@\"NSObject<NSCopying\""] declaration:@"value"] isEqualToString:@"NSObject * value"] && ![qualifiers.protocols containsObject:@"NSCopying"],@"An unclosed protocol group cannot fabricate conformance");
        HDType *partialProtocols=[qualifiers decode:"@\"NSObject<NSCopying><NSSecureCoding\""];
        HDCheck([[partialProtocols declaration:@"value"] isEqualToString:@"NSObject<NSCopying> * value"] && ![qualifiers.protocols containsObject:@"NSSecureCoding"],@"Completed protocol groups survive a later unclosed group");
        HDType *noisyProtocols=[qualifiers decode:"@\"NSObject<>tail<,NSCopying>\""];
        HDCheck([[noisyProtocols declaration:@"value"] isEqualToString:@"NSObject<NSCopying> * value"],@"Malformed qualifier text keeps only representable completed protocols");
        NSString *qualifierWarnings=[qualifiers.warnings componentsJoinedByString:@"\n"];
        HDCheck([qualifierWarnings containsString:@"Unterminated object protocol"] && [qualifierWarnings containsString:@"Trailing text"] && [qualifierWarnings containsString:@"Empty object protocol qualifier"] && [qualifierWarnings containsString:@"Empty object protocol name"],@"Each malformed protocol qualifier boundary reports its recovery");

        // A named value field can precede its complete definition in another encoding.
        [decoder decode:"{Container=\"child\"{Deferred}}"];
        [decoder decode:"{Deferred=i}"];
        header=decoder.structureHeader;
        NSRange deferred=[header rangeOfString:@"struct HD_Deferred {"],container=[header rangeOfString:@"struct HD_Container {"];
        HDCheck(deferred.location!=NSNotFound && container.location!=NSNotFound && deferred.location<container.location,@"Deferred value dependency is emitted first");
        [decoder decode:"{BadCycle=\"self\"{BadCycle}}"];
        [decoder decode:"{OpaqueOwner=\"value\"{Opaque}}"];
        header=decoder.structureHeader;
        HDCheck([header containsString:@"void * self_0; /* aggregate has a recursive value dependency"],@"Recursive value layout is annotated rather than emitted illegally");
        HDCheck([header containsString:@"void * value_0; /* opaque aggregate has no complete layout"],@"Opaque value field is annotated");
        HDCheck([header containsString:@"struct HD_Pair *next_3;"],@"Pointer recursion retains its original declaration");

        // These used to emit unterminated/invalid arrays or fabricated pointer layers.
        for(NSString *encoding in @[@"",@"^",@"^b3",@"r",@"[3i",@"[0i]",@"[i]",@"[999999999999999999999999999999i]",@"[4v]",@"[4rv]",@"[4b3]",@"{Broken=i",@"b",@"b999999999999999999999999999",@"A",@"Av",@"A[3i]",@"AAi",@"Ari",@"!"]){
            HDTypeDecoder *odd=[HDTypeDecoder new];
            HDType *type=[odd decode:encoding.UTF8String];
            HDCheck(odd.warnings.count>0,[NSString stringWithFormat:@"Malformed encoding must warn: %@",encoding]);
            HDCheck(![type.kind isEqualToString:@"array"],[NSString stringWithFormat:@"Malformed array survived: %@",encoding]);
        }
        HDCheck([[[[HDTypeDecoder new] decode:"^"] declaration:@"p"] isEqualToString:@"void * /* unknown */ p"],@"Truncated pointer falls back to one void pointer");
        HDType *bitfieldPointer=[decoder decode:"^b3"];
        HDCheck([[bitfieldPointer declaration:@"bitfieldPointer"] isEqualToString:@"void * /* unknown */ bitfieldPointer"],@"Pointer to bitfield cannot become an illegal pointer bitfield declaration");
        HDType *pointerArray=[decoder decode:"[2^b3]"];
        HDCheck([[pointerArray declaration:@"pointerArray"] isEqualToString:@"void * /* unknown */ pointerArray[2]"],@"Nested invalid bitfield pointer keeps a valid array declaration");
        HDType *opaque=[decoder decode:"{Missing}"];
        HDCheck([[opaque declaration:@"opaqueValue"] isEqualToString:@"void * /* opaque aggregate HD_Missing */ opaqueValue"],@"Opaque aggregate cannot become an incomplete value ivar or property");
        HDType *opaqueArray=[decoder decode:"[2{Missing}]"];
        HDCheck([[opaqueArray declaration:@"opaqueArray"] isEqualToString:@"void * /* opaque aggregate HD_Missing */ opaqueArray"],@"Array of opaque values cannot claim an unknown element size");
        HDType *opaquePointer=[decoder decode:"^{Missing}"];
        HDCheck([[opaquePointer declaration:@"opaquePointer"] isEqualToString:@"struct HD_Missing *opaquePointer"],@"Pointer to an opaque aggregate remains representable");
        HDType *opaqueAtomicPointer=[decoder decode:"^A{Missing}"];
        HDCheck([[opaqueAtomicPointer declaration:@"opaqueAtomicPointer"] isEqualToString:@"void * /* opaque aggregate HD_Missing */ opaqueAtomicPointer"],@"Pointer to an atomic opaque aggregate cannot construct an incomplete atomic value type");
        HDType *atomicOpaquePointer=[decoder decode:"A^{Missing}"];
        HDCheck([[atomicOpaquePointer declaration:@"atomicOpaquePointer"] isEqualToString:@"_Atomic(struct HD_Missing *) atomicOpaquePointer"],@"Atomic pointer to an opaque aggregate only needs the ordinary pointer's forward declaration");
        [decoder decode:"{Known=i}"];
        HDCheck([[[decoder decode:"{Known}"] declaration:@"knownValue"] isEqualToString:@"struct HD_Known knownValue"],@"Previously discovered complete layout can be used by value");
        [decoder decode:"{QualifiedVoid=\"item\"rv}"];
        HDCheck([decoder.structureHeader containsString:@"void * /* invalid void field */ item_0;"],@"Qualified void aggregate fields cannot become invalid by-value declarations");
        for(NSString *encoding in @[@"jv",@"j@",@"j^i",@"jAi",@"jB"]){
            HDTypeDecoder *odd=[HDTypeDecoder new];HDType *type=[odd decode:encoding.UTF8String];
            HDCheck(odd.warnings.count>0 && [[type declaration:@"value"] isEqualToString:@"void * /* unknown */ value"],@"Invalid complex combinations produce a declarable warning fallback");
        }
        NSMutableString *deep=[NSMutableString string];for(int i=0;i<1024;i++)[deep appendString:@"^"];[deep appendString:@"i"];
        HDTypeDecoder *bounded=[HDTypeDecoder new];[bounded decode:deep.UTF8String];
        HDCheck(bounded.warnings.count>0,@"Deep pointer recursion is bounded");
        NSMutableString *large=[NSMutableString string];for(int i=0;i<65536;i++)[large appendString:@"i"];
        HDTypeDecoder *oversized=[HDTypeDecoder new];[oversized decode:large.UTF8String];
        HDCheck(oversized.warnings.count==1,@"Oversized encoding is rejected");
        HDTypeDecoder *diagnostics=[HDTypeDecoder new];
        for(NSUInteger i=0;i<300;i++)[diagnostics decode:"^@"];
        HDCheck(diagnostics.warnings.count==1,@"Repeated ownership limitations use only one diagnostic slot");
        [diagnostics warn:@"A later distinct metadata failure"];
        HDCheck(diagnostics.warnings.count==2 && [diagnostics.warnings.lastObject isEqualToString:@"A later distinct metadata failure"],@"Repeated warnings cannot hide a later distinct failure");
        for(NSUInteger i=0;i<300;i++)[diagnostics warn:[NSString stringWithFormat:@"Distinct warning %lu",(unsigned long)i]];
        HDCheck(diagnostics.warnings.count==257 && [diagnostics.warnings.lastObject isEqualToString:@"Further metadata warnings suppressed."],@"Distinct warnings retain the original bound and suppression marker");
        HDCheck(!HDIdentifier(@"Module.Type") && !HDIdentifier(@"bad-name") && HDIdentifier(@"_Valid2"),@"Objective-C identifiers");
        HDCheck(HDIdentifier(@"int") && !HDDeclarationIdentifier(@"int") && !HDDeclarationIdentifier(@"return") && !HDDeclarationIdentifier(@"_Atomic") && !HDDeclarationIdentifier(@"__kindof"),@"Plain declaration names reject language keywords without changing selector spelling rules");
        HDCheck(HDDeclarationIdentifier(@"_Valid2") && HDDeclarationIdentifier(@"class") && HDDeclarationIdentifier(@"new"),@"C++-only keywords remain valid names in Objective-C headers");
        HDCheck(HDSelectorIdentifier(@"int") && HDSelectorIdentifier(@"return") && HDSelectorIdentifier(@"__const__") && HDSelectorIdentifier(@"_Valid2"),@"Selectors accept Clang's keyword tokens and their aliases");
        HDCheck(!HDSelectorIdentifier(@"_Atomic") && !HDSelectorIdentifier(@"__attribute__") && !HDSelectorIdentifier(@"bad-name") && !HDSelectorIdentifier(@""),@"Non-selector keyword tokens cannot become methods or custom accessors");

        // Deterministic malformed corpus: exercise termination and bounded diagnostics.
        const char alphabet[]="^[]{}()@\"bri?0129=v!";uint32_t state=0x4844554d;
        for(int sample=0;sample<2000;sample++){
            char bytes[128];size_t length=(size_t)(sample%127+1);
            for(size_t i=0;i<length;i++){state=state*1664525u+1013904223u;bytes[i]=alphabet[state%(sizeof(alphabet)-1)];}bytes[length]=0;
            HDTypeDecoder *odd=[HDTypeDecoder new];HDType *type=[odd decode:bytes];
            HDCheck([type declaration:@"value"].length>0,@"Malformed corpus declaration");
            [odd decodeMethod:bytes];HDCheck(odd.warnings.count<=257,@"Warnings are bounded");
        }
        if(argc==2){
            NSString *output=@(argv[1]);
            NSMutableString *arrayProtocol=[NSMutableString stringWithString:@"\n@protocol HDDecoderObjectArrayParameters\n"];
            NSUInteger arrayIndex=0;
            for(NSString *encoding in [arrayParameters.allKeys sortedArrayUsingSelector:@selector(compare:)]){
                NSArray<HDType *> *types=[decoder decodeMethod:encoding.UTF8String];
                if(types.count==4)[arrayProtocol appendFormat:@"- (void)array%lu:(%@)values;\n",(unsigned long)arrayIndex++,types[3].abstractType];
            }
            [arrayProtocol appendString:@"@end\n"];
            NSMutableString *declarations=[NSMutableString stringWithFormat:@"\n%@;\n%@;\n%@;\n%@;\n%@;\n%@;\n%@;\n%@;\n%@;\n%@;\n",[pair declaration:@"pair"],[[decoder decode:"^[3i]"] declaration:@"arrayPointer"],[bitfieldPointer declaration:@"bitfieldPointer"],[pointerArray declaration:@"pointerArray"],[opaque declaration:@"opaqueValue"],[opaqueArray declaration:@"opaqueArray"],[opaquePointer declaration:@"opaquePointer"],[[decoder decode:"^?"] declaration:@"callback"],[[decoder decode:"^^?"] declaration:@"callbackPointer"],[[decoder decode:"[2^?]"] declaration:@"callbacks"]];
            [declarations appendString:arrayProtocol];
            [declarations appendString:preambleDeclarations];
            [declarations appendFormat:@"\n%@;\n%@ HDDecoderObjectUnionRoundTrip(%@ value);\n",[objectUnion declaration:@"objectUnion"],objectUnion.abstractType,objectUnion.abstractType];
            [declarations appendFormat:@"\n%@;\n%@;\n",[opaqueAtomicPointer declaration:@"opaqueAtomicPointer"],[atomicOpaquePointer declaration:@"atomicOpaquePointer"]];
            [declarations appendFormat:@"\n%@;\n%@;\n%@;\n",[[decoder decode:"^[1048576[1048576[1048576c]]]"] declaration:@"arrayByteBoundary"],[[decoder decode:"^[1048576[1048576[524287i]]]"] declaration:@"arrayIntBoundary"],[[decoder decode:"^[1048576^[1048576[1048576i]]]"] declaration:@"arrayPointerBoundary"]];
            NSUInteger oversizedIndex=0;
            for(NSString *encoding in [oversizedArrays.allKeys sortedArrayUsingSelector:@selector(compare:)])
                [declarations appendFormat:@"\nstruct HDOversizedArrayCase%lu { %@; };\n",(unsigned long)oversizedIndex++,[[decoder decode:encoding.UTF8String] declaration:@"storage"]];
            [decoder decode:"{OversizedArrayField=^[1048576[1048576[1048576i]]]i}"];
            [declarations appendFormat:@"\n%@;\n",[keywordObject declaration:@"keywordObject"]];
            [declarations appendFormat:@"\n%@;\n%@;\n",[partialProtocols declaration:@"partialProtocols"],[noisyProtocols declaration:@"noisyProtocols"]];
            NSUInteger index=0;
            for(NSString *encoding in [objectStorage.allKeys sortedArrayUsingSelector:@selector(compare:)])
                [declarations appendFormat:@"\nstruct HDStorageCase%lu { %@; };\n",(unsigned long)index++,[[decoder decode:encoding.UTF8String] declaration:@"storage"]];
            // Match the production generator: decode every declaration first,
            // then snapshot the shared types and their collected forward names.
            NSString *source=[decoder.structureHeader stringByAppendingString:declarations];
            NSRange stringForward=[source rangeOfString:@"@class NSString;"],stringStorage=[source rangeOfString:@"NSString * __unsafe_unretained /* ARC ownership unavailable */ *storage;"];
            HDCheck(stringForward.location!=NSNotFound && stringStorage.location!=NSNotFound && NSMaxRange(stringForward)<stringStorage.location,@"The standalone header declares NSString before its ownership-qualified storage pointer");
            NSError *error=nil;
            HDCheck([source writeToFile:output atomically:YES encoding:NSUTF8StringEncoding error:&error],error.localizedDescription?:@"Write generated fixture");
        }
        fprintf(stderr,"Type decoder: %s (%lu failures)\n",failures?"FAILED":"passed",(unsigned long)failures);
        return failures?1:0;
    }
}
