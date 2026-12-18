#include <stdint.h>
#include <string.h>
#include <unistd.h>
#if __has_feature(ptrauth_calls)
#include <ptrauth.h>
#endif
#import "HDHeaderGenerator.h"
#import "HDTypeDecoder.h"
#import "HDumpFiles.h"
#import <objc/runtime.h>
#import <CommonCrypto/CommonDigest.h>
#include <dlfcn.h>
#include <stdlib.h>

static NSString *HDString(const char *p) {return p?[NSString stringWithUTF8String:p]?:@"":@"";}
static NSString *HDDigestedHeaderFile(NSString *leaf) {
    NSData *bytes=[leaf dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];CC_SHA256(bytes.bytes,(CC_LONG)bytes.length,digest);
    NSMutableString *shortened=[NSMutableString stringWithFormat:@"%@-",[leaf substringToIndex:MIN(leaf.length,160u)]];
    for(NSUInteger i=0;i<sizeof(digest);i++)[shortened appendFormat:@"%02x",(unsigned)digest[i]];
    [shortened appendString:@".h"];return shortened;
}
static NSString *HDHeaderFile(NSString *name,NSString *suffix) {
    // All callers use validated ASCII declaration identifiers. Keep ordinary
    // names, but map oversized leaves before either writing or importing them.
    NSString *leaf=[name stringByAppendingString:suffix];
    return leaf.length<=255?leaf:HDDigestedHeaderFile(leaf);
}
static NSDictionary<NSString *,NSString *> *HDUniqueHeaderFiles(NSArray<NSString *> *files,HDTypeDecoder *decoder) {
    // ObjC names are case-sensitive; common Mac export destinations are not.
    // Reserve every existing spelling before assigning aliases, including the
    // shared types file, so no generated alias can overwrite another header.
    NSMutableDictionary<NSString *,NSNumber *> *counts=[NSMutableDictionary dictionary];
    NSMutableSet *occupied=[NSMutableSet set];
    for(NSString *file in files){
        [decoder checkpoint];NSString *key=file.lowercaseString;
        counts[key]=@([counts[key] unsignedIntegerValue]+1);[occupied addObject:key];
    }
    NSMutableDictionary *renamed=[NSMutableDictionary dictionary];
    for(NSString *file in [files sortedArrayUsingSelector:@selector(compare:)]){
        [decoder checkpoint];if([counts[file.lowercaseString] unsignedIntegerValue]<2)continue;
        NSString *base=HDDigestedHeaderFile(file),*candidate=base;NSUInteger suffix=0;
        while([occupied containsObject:candidate.lowercaseString]){
            [decoder checkpoint];candidate=[NSString stringWithFormat:@"%@-%lu.h",base.stringByDeletingPathExtension,(unsigned long)++suffix];
        }
        renamed[file]=candidate;[occupied addObject:candidate.lowercaseString];
        [decoder warn:[NSString stringWithFormat:@"Header filename %@ conflicts without case sensitivity; emitted %@.",file,candidate]];
    }
    return renamed;
}
static NSString *HDRemapHeaderImports(NSString *text,NSDictionary<NSString *,NSString *> *renamed,HDTypeDecoder *decoder) {
    if(!renamed.count)return text;
    NSMutableArray<NSString *> *lines=[[text componentsSeparatedByString:@"\n"] mutableCopy];
    for(NSUInteger i=0;i<lines.count;i++){
        [decoder checkpoint];NSString *line=lines[i];
        if(![line hasPrefix:@"#import \""] || ![line hasSuffix:@"\""])continue;
        NSString *dependency=[line substringWithRange:NSMakeRange(9,line.length-10)],*mapped=renamed[dependency];
        if(mapped)lines[i]=[NSString stringWithFormat:@"#import \"%@\"",mapped];
    }
    return [lines componentsJoinedByString:@"\n"];
}
static NSString *HDSDKRootHeader(NSString *name) {
    if([name isEqualToString:@"NSObject"])return @"#import <objc/NSObject.h>\n";
    if([name isEqualToString:@"NSProxy"])return @"#import <Foundation/NSProxy.h>\n";
    return nil;
}
static BOOL HDWriteGeneratedHeader(NSString *text,NSString *file,NSString *directory,NSError **error) {
    NSError *failure=nil;
    if([text writeToFile:[directory stringByAppendingPathComponent:file] atomically:YES encoding:NSUTF8StringEncoding error:&failure])return YES;
    // Cocoa filesystem codes are not CLI exit statuses. Preserve the failed
    // header and Foundation explanation while classifying this as output I/O.
    if(error)*error=HDError(74,[NSString stringWithFormat:@"Cannot write header %@: %@",file,failure.localizedDescription?:@"Write failed."]);
    return NO;
}
static BOOL HDNeedsInitFamilyFallback(NSString *selector,HDType *result,BOOL instance,Class __unsafe_unretained receiver,HDTypeDecoder *decoder) {
    if(!instance || !result.objectType)return NO;
    const char *name=selector.UTF8String;while(*name=='_')name++;
    if(strncmp(name,"init",4)!=0 || (name[4]>='a' && name[4]<='z'))return NO;
    if([result.base isEqualToString:@"Class"] || [result.base isEqualToString:@"const Class"])return YES;
    // A named-object property can preserve a result that method encodings
    // erase to id. If the client imported that class, ARC also rejects an init
    // result unrelated to its receiver. Runtime metadata omits a source 'none'
    // attribute; recover it only when both actual hierarchies are known.
    if(!receiver)return NO; // Protocol declarations have no receiver to compare.
    NSString *base=[result.base hasPrefix:@"const "]?[result.base substringFromIndex:6]:result.base;
    NSRange end=[base rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"< "]];
    NSString *className=end.location==NSNotFound?base:[base substringToIndex:end.location];
    if([className isEqualToString:@"id"])return NO;
    Class __unsafe_unretained resultClass=objc_lookUpClass(className.UTF8String);if(!resultClass)return NO;
    for(Class __unsafe_unretained walk=receiver;walk;walk=class_getSuperclass(walk)){[decoder checkpoint];if(walk==resultClass)return NO;}
    for(Class __unsafe_unretained walk=resultClass;walk;walk=class_getSuperclass(walk)){[decoder checkpoint];if(walk==receiver)return NO;}
    return YES;
}
static NSString *HDProperty(objc_property_t property,HDTypeDecoder *decoder,BOOL classProperty,NSMutableSet<NSString *> *seen,NSString *owner,NSMutableDictionary<NSString *,NSString *> *getters,NSMutableDictionary<NSString *,NSString *> *setters,Class __unsafe_unretained receiver) {
    [decoder checkpoint];
    NSString *name=HDString(property_getName(property));
    if(!HDDeclarationIdentifier(name)){[decoder warn:[NSString stringWithFormat:@"Property name '%@' is not a declaration identifier; skipped.",HDComment(name)]];return @"";}
    // Categories merge their property tables into the class without removing
    // redeclarations. Match class_getProperty's first-entry lookup, with separate
    // name sets for instance and class properties (both may have the same name).
    if([seen containsObject:name]){[decoder warn:[NSString stringWithFormat:@"%@ has duplicate %@ property %@; kept the first runtime entry.",owner,classProperty?@"class":@"instance",name]];return @"";}
    [seen addObject:name];
    NSMutableArray *flags=[NSMutableArray array];HDType *type=[HDType new];BOOL dynamic=NO,hasType=NO,hasGetter=NO,hasSetter=NO;
    unsigned count=0;objc_property_attribute_t *attrs=property_copyAttributeList(property,&count);
    @try{
        [decoder checkpoint];
        if(count>256)[decoder warn:[NSString stringWithFormat:@"Property %@ exceeds the 256-attribute limit; attributes were truncated.",name]];
        if(classProperty)[flags addObject:@"class"];
        for(unsigned i=0;attrs && i<MIN(count,256u);i++){
            NSString *key=HDString(attrs[i].name),*value=HDString(attrs[i].value);
            if([key isEqualToString:@"T"]){
                if(hasType)[decoder warn:[NSString stringWithFormat:@"Property %@ has duplicate type attributes; kept its first encoding.",name]];
                else{type=[decoder decode:attrs[i].value];hasType=YES;}
            }
            else if([key isEqualToString:@"R"])[flags addObject:@"readonly"];
            else if([key isEqualToString:@"C"])[flags addObject:@"copy"];
            else if([key isEqualToString:@"&"])[flags addObject:@"strong"];
            else if([key isEqualToString:@"W"])[flags addObject:@"weak"];
            else if([key isEqualToString:@"N"])[flags addObject:@"nonatomic"];
            // libobjc preserves repeated keys and looks up the first match. Emit
            // one accessor per kind; malformed entries may yield to a valid one.
            else if([key isEqualToString:@"G"]){
                if(hasGetter)[decoder warn:[NSString stringWithFormat:@"Property %@ has duplicate getter attributes; kept its first valid accessor.",name]];
                else if(HDSelectorIdentifier(value)){[flags addObject:[@"getter=" stringByAppendingString:value]];hasGetter=YES;}
                else [decoder warn:[NSString stringWithFormat:@"Property %@ has an invalid getter; ignored that accessor attribute.",name]];
            }
            else if([key isEqualToString:@"S"]){
                if(hasSetter)[decoder warn:[NSString stringWithFormat:@"Property %@ has duplicate setter attributes; kept its first valid accessor.",name]];
                else if([value hasSuffix:@":"] && HDSelectorIdentifier([value substringToIndex:value.length-1])){[flags addObject:[@"setter=" stringByAppendingString:value]];hasSetter=YES;}
                else [decoder warn:[NSString stringWithFormat:@"Property %@ has an invalid setter; ignored that accessor attribute.",name]];
            }
            else if([key isEqualToString:@"D"])dynamic=YES;
        }
    }@finally{free(attrs);}
    NSString *omittedSetter=nil;
    if(hasSetter && [flags containsObject:@"readonly"]){
        for(NSString *flag in flags)if([flag hasPrefix:@"setter="]){omittedSetter=flag;break;}
        [flags removeObject:omittedSetter];
        [decoder warn:[NSString stringWithFormat:@"Property %@ is readonly but names %@; omitted its conflicting setter attribute.",name,omittedSetter]];
    }
    if(!hasType)[decoder warn:[NSString stringWithFormat:@"Property %@ has no type encoding; represented as void *.",name]];
    if(![flags containsObject:@"nonatomic"])[flags addObject:@"atomic"];
    if(![flags containsObject:@"readonly"])[flags addObject:@"readwrite"];
    NSUInteger ownership=0;
    for(NSString *flag in @[@"copy",@"strong",@"weak"])if([flags containsObject:flag])ownership++;
    if(ownership>1){[flags removeObject:@"strong"];[flags removeObject:@"weak"];if(![flags containsObject:@"copy"])[flags addObject:@"strong"];[decoder warn:@"Conflicting property ownership attributes; selected one."];}
    if(!ownership)[flags addObject:@"assign"];
    if([type.kind isEqualToString:@"array"] || [type.kind isEqualToString:@"bitfield"] || type.isVoid){type=[HDType new];[decoder warn:@"Invalid property type replaced by void *. "];}
    if(!type.objectType){
        if([flags containsObject:@"copy"] || [flags containsObject:@"strong"] || [flags containsObject:@"weak"])[decoder warn:@"Object ownership attribute on a non-object property; used assign."];
        [flags removeObject:@"copy"];[flags removeObject:@"strong"];[flags removeObject:@"weak"];
        if(![flags containsObject:@"assign"])[flags addObject:@"assign"];
    }
    flags=[[NSOrderedSet orderedSetWithArray:flags].array mutableCopy];
    NSMutableArray *notes=[NSMutableArray array];if(dynamic)[notes addObject:@"@dynamic"];
    if(omittedSetter)[notes addObject:[@"readonly metadata also names " stringByAppendingString:omittedSetter]];
    NSString *line=[NSString stringWithFormat:@"@property%@ %@;%@\n",flags.count?[NSString stringWithFormat:@" (%@)",[flags componentsJoinedByString:@", "]]:@"",[type declaration:name],notes.count?[@" // " stringByAppendingString:[notes componentsJoinedByString:@"; "]]:@""];
    NSString *getter=name;
    for(NSString *flag in flags)if([flag hasPrefix:@"getter="]){getter=[flag substringFromIndex:7];break;}
    // A property creates an implicit getter even if no method table entry
    // exists. ARC requires an instance dealloc to return void, which is never
    // a legal property type. Keep the metadata without publishing that getter.
    if(!classProperty && [getter isEqualToString:@"dealloc"]){
        [decoder warn:[NSString stringWithFormat:@"Property %@ uses instance getter dealloc; ARC requires void, so its declaration was retained only in a comment.",name]];
        return [@"// Omitted under ARC (dealloc getter must return void): " stringByAppendingString:line];
    }
    if(getters)getters[getter]=HDNeedsInitFamilyFallback(getter,type,!classProperty,receiver,decoder)?[NSString stringWithFormat:@"- (%@)%@ __attribute__((objc_method_family(none))) /* ARC method family unavailable */;\n",type.abstractType,getter]:@"";
    // Runtime setter encodings erase the object class (v@:@); a separate id
    // parameter can conflict with a named-object property's implicit setter.
    // Only an emitted property may replace its erased runtime setter signature.
    // Reuse the validated type/accessors and duplicate selection above, including
    // malformed S recovery and the attribute limit; omitted metadata declares nothing.
    if(type.objectType && ![type.base isEqualToString:@"Class"] && ![type.base isEqualToString:@"const Class"] && ![flags containsObject:@"readonly"]){
        NSString *setter=nil;
        for(NSString *flag in flags)if([flag hasPrefix:@"setter="]){setter=[flag substringFromIndex:7];break;}
        if(!setter)setter=[NSString stringWithFormat:@"set%@%@:",[name substringToIndex:1].uppercaseString,[name substringFromIndex:1]];
        setters[setter]=[NSString stringWithFormat:@"%c (void)%@(%@)arg1;\n",classProperty?'+':'-',setter,type.abstractType];
    }
    return line;
}
static NSString *HDMethod(SEL sel,const char *encoding,Method method,BOOL instance,HDTypeDecoder *decoder,Class __unsafe_unretained receiver) {
    [decoder checkpoint];
    NSString *selector=HDString(sel_getName(sel));
    // Compiler-generated ivar ctor/dtor; never declared in headers, not worth a warning.
    if([selector isEqualToString:@".cxx_destruct"] || [selector isEqualToString:@".cxx_construct"])return @"";
    NSArray *labels=[selector componentsSeparatedByString:@":"];
    NSUInteger arguments=labels.count-1;
    if(!selector.length || (arguments && ![selector hasSuffix:@":"])){
        [decoder warn:[NSString stringWithFormat:@"Method selector '%@' cannot be represented as an Objective-C declaration; skipped.",HDComment(selector)]];return @"";
    }
    if(arguments>256){[decoder warn:[NSString stringWithFormat:@"Method selector '%@' exceeds the 256-argument limit; skipped.",HDComment(selector)]];return @"";}
    // An argument-taking selector may have empty keyword pieces, e.g. foo::.
    // Objective-C spells that method as foo:(id)a :(id)b; only nonempty pieces
    // need identifier validation. A no-argument selector still needs its name.
    for(NSUInteger i=0;i<(arguments?:1);i++)if((!arguments || [labels[i] length]) && !HDSelectorIdentifier(labels[i])){
        [decoder warn:[NSString stringWithFormat:@"Method selector '%@' has an unrepresentable identifier; skipped.",HDComment(selector)]];return @"";
    }
    NSArray<HDType *> *types=[decoder decodeMethod:method?method_getTypeEncoding(method):encoding];
    if(types.count!=arguments+3){[decoder warn:[@"Inconsistent signature for " stringByAppendingString:selector]];return @"";}
    HDType *result=types[0];
    NSMutableString *line=[NSMutableString stringWithFormat:@"%c (%@)",instance?'-':'+',result.abstractType];
    if(!arguments)[line appendString:selector];
    for(NSUInteger i=0;i<arguments;i++){
        HDType *type=types[i+3];
        [line appendFormat:@"%@%@:(%@)arg%lu",i?@" ":@"",labels[i],type.abstractType,(unsigned long)i+1];
    }
    // Only the exact unary instance selector is ARC's dealloc family. Runtime
    // metadata can carry a non-void result, which cannot be redeclared under
    // ARC. Preserve that signature as a comment instead of inventing a result.
    if(instance && [selector isEqualToString:@"dealloc"] && !([result.kind isEqualToString:@"scalar"] && [result.base isEqualToString:@"void"])){
        [decoder warn:[NSString stringWithFormat:@"Instance method dealloc returns %@; ARC requires void, so its signature was retained only in a comment.",result.abstractType]];
        return [NSString stringWithFormat:@"// Omitted under ARC (dealloc must return void): %@;\n",line];
    }
    // ARC infers init after leading underscores unless the next byte is a
    // lowercase letter. Class and known unrelated object classes cannot be init
    // results; source may explicitly use objc_method_family(none), which runtime
    // metadata does not retain. Keep this representable signature declarable.
    if(HDNeedsInitFamilyFallback(selector,result,instance,receiver,decoder)){
        [line appendString:@" __attribute__((objc_method_family(none))) /* ARC method family unavailable */"];
        [decoder warn:[NSString stringWithFormat:@"Method %@ returns %@ with an init-family name; used objc_method_family(none).",selector,result.abstractType]];
    }
    [line appendString:@";\n"];return line;
}
static NSString *HDCategory(Method method,NSString *className) {
    IMP implementation=method_getImplementation(method);
    const void *address=(const void *)implementation;
#if __has_feature(ptrauth_calls)
    address=ptrauth_strip(address,ptrauth_key_function_pointer);
#endif
    Dl_info info={0};if(!dladdr(address,&info) || !info.dli_sname)return nil;
    NSString *symbol=HDString(info.dli_sname);
    NSString *prefix=[NSString stringWithFormat:@"[%@(",className];NSRange start=[symbol rangeOfString:prefix];
    if(start.location==NSNotFound)return nil;
    NSString *tail=[symbol substringFromIndex:NSMaxRange(start)];NSRange end=[tail rangeOfString:@")"];
    if(end.location==NSNotFound)return nil;
    NSString *name=[tail substringToIndex:end.location];return HDDeclarationIdentifier(name)?name:nil;
}
// Public runtime APIs merge categories into the class. Attribute methods by their
// implementation image so categories extending classes in other images are exported.
static NSString *HDExternalCategories(Class __unsafe_unretained cls,const char *imagePath,HDTypeDecoder *decoder) {
    NSString *name=HDString(class_getName(cls));
    if(!HDClassIdentifier(name) || [name hasPrefix:@"_Tt"] || [name hasPrefix:@"$s"])return nil;
    NSMutableDictionary<NSString *,NSMutableArray<NSString *> *> *groups=[NSMutableDictionary dictionary];
    for(unsigned meta=0;meta<2;meta++){
        unsigned count=0;Method *methods=class_copyMethodList(meta?object_getClass(cls):cls,&count);
        @try{
            [decoder checkpoint];
            if(count>65536)[decoder warn:[NSString stringWithFormat:@"Category method scan for %@ exceeds 65536 entries; remaining methods were omitted.",name]];
            NSMutableSet *seen=[NSMutableSet set];
            for(unsigned i=0;methods && i<MIN(count,65536u);i++){
                [decoder checkpoint];
                const void *address=(const void *)method_getImplementation(methods[i]);
    #if __has_feature(ptrauth_calls)
                address=ptrauth_strip(address,ptrauth_key_function_pointer);
    #endif
                Dl_info info={0};
                if(!dladdr(address,&info) || !info.dli_fname || strcmp(info.dli_fname,imagePath)!=0)continue;
                NSString *selector=HDString(sel_getName(method_getName(methods[i])));
                if([seen containsObject:selector])continue;[seen addObject:selector];
                NSString *line=HDMethod(method_getName(methods[i]),NULL,methods[i],!meta,decoder,cls);
                if(!line.length)continue;
                NSString *category=HDCategory(methods[i],name)?:@"HeaderDumpRecovered";
                if(!groups[category])groups[category]=[NSMutableArray array];
                [groups[category] addObject:line];
            }
        }@finally{free(methods);}
    }
    if(!groups.count)return nil;
    NSMutableString *out=[NSMutableString stringWithFormat:@"// Import the declaring header for %@ before this file.\n",name];
    NSString *rootHeader=HDSDKRootHeader(name);if(rootHeader)[out appendString:rootHeader];
    for(NSString *category in [groups.allKeys sortedArrayUsingSelector:@selector(compare:)])
        [out appendFormat:@"@interface %@ (%@)\n%@\n@end\n",name,category,[groups[category] componentsJoinedByString:@""]];
    return out;
}
static NSArray<NSString *> *HDAdoptions(Protocol *__unsafe_unretained *protocols,unsigned count,HDTypeDecoder *decoder) {
    NSMutableArray *names=[NSMutableArray array];
    for(unsigned i=0;protocols && i<MIN(count,65536u);i++){
        [decoder checkpoint];
        NSString *name=HDString(protocol_getName(protocols[i]));
        if(HDDeclarationIdentifier(name))[names addObject:name];
        else [decoder warn:[NSString stringWithFormat:@"Protocol name '%@' is not a declaration identifier; skipped.",HDComment(name)]];
    }
    return [names sortedArrayUsingSelector:@selector(compare:)];
}
static NSString *HDAdoptString(NSArray *names){return names.count?[NSString stringWithFormat:@" <%@>",[names componentsJoinedByString:@", "]]:@"";}
static void HDCollectProtocol(Protocol *p,NSMutableDictionary *all,NSUInteger depth,HDTypeDecoder *decoder) {
    [decoder checkpoint];
    if(!p)return;NSString *name=HDString(protocol_getName(p));
    if(!HDDeclarationIdentifier(name)){[decoder warn:[NSString stringWithFormat:@"Protocol name '%@' is not a declaration identifier; skipped.",HDComment(name)]];return;}
    if(all[name])return;
    if(depth>64 || all.count>=65536){[decoder warn:@"Protocol collection exceeded its depth/count limit; remaining protocols were omitted."];return;}
    all[name]=p;unsigned count=0;Protocol *__unsafe_unretained *parents=protocol_copyProtocolList(p,&count);
    @try{
        [decoder checkpoint];
        if(count>65536)[decoder warn:[NSString stringWithFormat:@"Protocol %@ has more than 65536 parents; remaining adoptions were omitted.",name]];
        for(unsigned i=0;parents && i<MIN(count,65536u);i++)HDCollectProtocol(parents[i],all,depth+1,decoder);
    }@finally{free(parents);}
}
static NSString *HDProtocolHeader(Protocol *p,HDTypeDecoder *decoder) {
    NSArray *adopt=nil;
    unsigned count=0;Protocol *__unsafe_unretained *parents=protocol_copyProtocolList(p,&count);
    @try{
        [decoder checkpoint];
        if(count>65536)[decoder warn:[NSString stringWithFormat:@"Protocol %@ has more than 65536 parents; remaining adoptions were omitted.",HDString(protocol_getName(p))]];
        adopt=HDAdoptions(parents,count,decoder);
    }@finally{free(parents);}
    NSMutableString *out=[NSMutableString string];
    for(NSString *parent in adopt)[out appendFormat:@"#import \"%@\"\n",HDHeaderFile(parent,@"-Protocol.h")];
    // Foundation may already define an adopted protocol. Keep the dumped metadata
    // available for inspection while allowing clients to import its SDK declaration.
    [out appendString:@"#if defined(__clang__)\n#pragma clang diagnostic push\n#pragma clang diagnostic ignored \"-Wduplicate-protocol\"\n#endif\n"];
    [out appendFormat:@"@protocol %@%@\n",HDString(protocol_getName(p)),HDAdoptString(adopt)];
    NSArray<NSMutableSet<NSString *> *> *seenProperties=@[[NSMutableSet set],[NSMutableSet set]];
    NSArray<NSMutableSet<NSString *> *> *seenMethods=@[[NSMutableSet set],[NSMutableSet set]];
    NSArray<NSArray<NSMutableDictionary<NSString *,NSString *> *> *> *propertyGetters=@[
        @[[NSMutableDictionary dictionary],[NSMutableDictionary dictionary]],
        @[[NSMutableDictionary dictionary],[NSMutableDictionary dictionary]]
    ];
    NSString *owner=[@"Protocol " stringByAppendingString:HDString(protocol_getName(p))];
    NSArray<NSArray<NSMutableString *> *> *propertyHeaders=@[
        @[[NSMutableString string],[NSMutableString string]],
        @[[NSMutableString string],[NSMutableString string]]
    ];
    NSArray<NSArray<NSMutableDictionary<NSString *,NSString *> *> *> *propertySetters=@[
        @[[NSMutableDictionary dictionary],[NSMutableDictionary dictionary]],
        @[[NSMutableDictionary dictionary],[NSMutableDictionary dictionary]]
    ];
    // Collect accepted properties before either method section. A runtime
    // setter can belong to a different requirement than its property.
    for(int required=1;required>=0;required--)for(unsigned instance=0;instance<2;instance++){
        objc_property_t *properties=protocol_copyPropertyList2(p,&count,required,instance);
        @try{
            [decoder checkpoint];
            if(count>65536)[decoder warn:[NSString stringWithFormat:@"Protocol %@ has more than 65536 properties in a section; remaining properties were omitted.",HDString(protocol_getName(p))]];
            for(unsigned i=0;properties && i<MIN(count,65536u);i++)[propertyHeaders[required][instance] appendString:HDProperty(properties[i],decoder,!instance,seenProperties[instance],owner,propertyGetters[required][instance],propertySetters[required][instance],Nil)];
        }@finally{free(properties);}
    }
    for(int required=1;required>=0;required--){
        [out appendString:required?@"@required\n":@"@optional\n"];
        for(unsigned instance=0;instance<2;instance++){
            [out appendString:propertyHeaders[required][instance]];
            struct objc_method_description *methods=protocol_copyMethodDescriptionList(p,required,instance,&count);
            @try{
                [decoder checkpoint];
                if(count>65536)[decoder warn:[NSString stringWithFormat:@"Protocol %@ has more than 65536 methods in a section; remaining methods were omitted.",HDString(protocol_getName(p))]];
                for(unsigned i=0;methods && i<MIN(count,65536u);i++){
                    // Duplicate/implicit accessors still consume scan time even
                    // when they never reach HDMethod's decoding checkpoint.
                    [decoder checkpoint];
                    if(!methods[i].name)continue;
                    NSString *selector=HDString(sel_getName(methods[i].name));
                    // Runtime additions can repeat a selector, even across the
                    // required/optional lists. One declaration per +/- scope keeps
                    // the generated protocol valid; required is visited first.
                    if(propertySetters[required][instance][selector]){[seenMethods[instance] addObject:selector];continue;}
                    if([seenMethods[instance] containsObject:selector]){[decoder warn:[NSString stringWithFormat:@"%@ has duplicate %@ method %@; kept the first declaration (required before optional).",owner,instance?@"instance":@"class",HDComment(selector)]];continue;}
                    // A property in the other requirement section cannot replace
                    // this method: Clang would synthesize the property's requirement
                    // instead. Keep the runtime section and the property's object
                    // type, avoiding an erased id setter that conflicts under ARC.
                    NSString *line=propertySetters[!required][instance][selector];
                    if(line.length){
                        [out appendString:@"// Setter type recovered from property metadata; runtime requirement retained.\n"];
                        [decoder warn:[NSString stringWithFormat:@"%@ setter %@ has a different requirement than its property; retained its runtime requirement and recovered the property type.",owner,selector]];
                    }else line=HDMethod(methods[i].name,methods[i].types,NULL,instance,decoder,Nil);
                    if(line.length){[seenMethods[instance] addObject:selector];[out appendString:line];}
                }
            }@finally{free(methods);}
        }
    }
    // A dynamically assembled protocol may have property metadata without
    // accessor method entries. Wait for both method sections before adding a
    // fallback, then retain the property's required/optional and +/- scope.
    for(int required=1;required>=0;required--){
        NSMutableString *fallbacks=[NSMutableString string];
        for(unsigned instance=0;instance<2;instance++){
            NSDictionary<NSString *,NSString *> *getters=propertyGetters[required][instance];
            for(NSString *getter in [getters.allKeys sortedArrayUsingSelector:@selector(compare:)]){
                NSString *fallback=getters[getter];
                if(fallback.length && ![seenMethods[instance] containsObject:getter]){
                    [fallbacks appendFormat:@"// Getter declaration recovered from property metadata; no runtime method declaration.\n%@",fallback];
                    [seenMethods[instance] addObject:getter];
                    [decoder warn:[NSString stringWithFormat:@"%@ property getter %@ returns Class with an init-family name and has no runtime method declaration; used objc_method_family(none).",owner,getter]];
                }
            }
        }
        if(fallbacks.length)[out appendFormat:@"%@%@",required?@"@required\n":@"@optional\n",fallbacks];
    }
    [out appendString:@"@end\n#if defined(__clang__)\n#pragma clang diagnostic pop\n#endif\n"];return out;
}
static NSString *HDClassHeader(Class __unsafe_unretained cls,HDTypeDecoder *decoder,NSMutableDictionary *protocols,NSSet *localClasses) {
    NSString *name=HDString(class_getName(cls));Class __unsafe_unretained superClass=class_getSuperclass(cls);NSString *superName=HDString(class_getName(superClass));
    NSMutableString *out=[NSMutableString string];
    if(superClass && !HDClassIdentifier(superName)){
        [out appendFormat:@"// Superclass %@ cannot be declared as a class in this header.\n",HDComment(HDDemangle(superName)?:superName)];
        [decoder warn:[NSString stringWithFormat:@"Superclass of %@ cannot be represented in the generated header; omitted the inheritance clause.",name]];
        superClass=Nil;
    }
    if(superClass && [localClasses containsObject:superName])[out appendFormat:@"#import \"%@\"\n",HDHeaderFile(superName,@".h")];
    else if(superClass){
        NSString *rootHeader=HDSDKRootHeader(superName);
        if(rootHeader)[out appendString:rootHeader];
        else [out appendFormat:@"// Import the declaring image's header for superclass %@ before using this file.\n",HDComment(superName)];
    }
    NSArray *adopt=nil;
    unsigned count=0;Protocol *__unsafe_unretained *ps=class_copyProtocolList(cls,&count);
    @try{
        [decoder checkpoint];
        if(count>65536)[decoder warn:[NSString stringWithFormat:@"Class %@ has more than 65536 protocols; remaining adoptions were omitted.",name]];
        adopt=HDAdoptions(ps,count,decoder);
        for(unsigned i=0;ps && i<MIN(count,65536u);i++)HDCollectProtocol(ps[i],protocols,0,decoder);
    }@finally{free(ps);}
    for(NSString *protocol in adopt)[out appendFormat:@"#import \"%@\"\n",HDHeaderFile(protocol,@"-Protocol.h")];
    [out appendFormat:@"@interface %@%@%@\n",name,superClass?[NSString stringWithFormat:@" : %@",superName]:@"",HDAdoptString(adopt)];
    Ivar *ivars=class_copyIvarList(cls,&count);
    @try{
        [decoder checkpoint];
        if(count>65536)[decoder warn:[NSString stringWithFormat:@"Class %@ has more than 65536 ivars; remaining ivars were omitted.",name]];
        if(ivars && count)[out appendString:@"{\n@protected\n"];
        for(unsigned i=0;ivars && i<MIN(count,65536u);i++){
            [decoder checkpoint];
            NSString *ivar=HDString(ivar_getName(ivars[i]));
            if(!HDDeclarationIdentifier(ivar)){[decoder warn:[NSString stringWithFormat:@"Ivar name '%@' is not a declaration identifier; skipped.",HDComment(ivar)]];continue;}
            HDType *type=[decoder decode:ivar_getTypeEncoding(ivars[i])];
            if(type.isVoid){type.base=@"void * /* invalid void ivar */";[decoder warn:@"Invalid void ivar; represented as void *. "];}
            [out appendFormat:@"    %@; // offset %td\n",[type declaration:ivar],ivar_getOffset(ivars[i])];
        }
        if(ivars && count)[out appendString:@"}\n"];
    }@finally{free(ivars);}
    NSArray<NSMutableDictionary<NSString *,NSString *> *> *propertyGetters=@[[NSMutableDictionary dictionary],[NSMutableDictionary dictionary]];
    NSArray<NSMutableDictionary<NSString *,NSString *> *> *propertySetters=@[[NSMutableDictionary dictionary],[NSMutableDictionary dictionary]];
    for(unsigned metaclass=0;metaclass<2;metaclass++){
        objc_property_t *properties=class_copyPropertyList(metaclass?object_getClass(cls):cls,&count);
        @try{
            [decoder checkpoint];
            if(count>65536)[decoder warn:[NSString stringWithFormat:@"Class %@ has more than 65536 properties in a section; remaining properties were omitted.",name]];
            NSMutableSet *seen=[NSMutableSet set];NSString *owner=[@"Class " stringByAppendingString:name];
            Protocol *rootProtocol=objc_getProtocol("NSObject");
            BOOL adoptsRoot=NO;
            for(Class __unsafe_unretained walk=cls;rootProtocol && walk && !adoptsRoot;walk=class_getSuperclass(walk))adoptsRoot=class_conformsToProtocol(walk,rootProtocol);
            for(unsigned i=0;properties && i<MIN(count,65536u);i++){
                [decoder checkpoint];
                // Runtime encodings cannot tell NSUInteger (unsigned long) from unsigned
                // long long. Redeclaring <NSObject>'s hash/description/... from metadata
                // can contradict the SDK's protocol type under -Werror, and adds nothing.
                const char *propertyName=property_getName(properties[i]);
                if(!metaclass && adoptsRoot && propertyName && protocol_getProperty(rootProtocol,propertyName,YES,YES)){
                    [out appendFormat:@"// Property %@ is declared by <NSObject>; runtime redeclaration omitted.\n",HDComment(@(propertyName))];continue;
                }
                [out appendString:HDProperty(properties[i],decoder,metaclass,seen,owner,propertyGetters[metaclass],propertySetters[metaclass],cls)];
            }
        }@finally{free(properties);}
    }
    NSMutableDictionary<NSString *,NSMutableArray<NSString *> *> *categories=[NSMutableDictionary dictionary];
    for(unsigned metaclass=0;metaclass<2;metaclass++){
        NSMutableSet *seen=[NSMutableSet set],*declared=[NSMutableSet set];
        Method *methods=class_copyMethodList(metaclass?object_getClass(cls):cls,&count);
        @try{
            [decoder checkpoint];
            if(count>65536)[decoder warn:[NSString stringWithFormat:@"Class %@ has more than 65536 methods in a section; remaining methods were omitted.",name]];
            for(unsigned i=0;methods && i<MIN(count,65536u);i++){
                [decoder checkpoint];
                NSString *selector=HDString(sel_getName(method_getName(methods[i])));if([seen containsObject:selector])continue;[seen addObject:selector];
                if(propertySetters[metaclass][selector])continue;
                NSString *fallback=propertyGetters[metaclass][selector];
                char *resultType=fallback.length?method_copyReturnType(methods[i]):NULL;
                BOOL erasedResult=resultType && (strcmp(resultType,"@")==0 || strcmp(resultType,"r@")==0);free(resultType);
                NSString *line=nil;
                if(fallback.length && erasedResult && method_getNumberOfArguments(methods[i])==2){
                    // The property's named result survives where the getter's
                    // method encoding may say only id. Use the accepted property
                    // signature so ARC cannot re-infer init on that erased result.
                    line=fallback;
                    [decoder warn:[NSString stringWithFormat:@"Property getter %@ has an incompatible init-family result; recovered its declaration from property metadata with objc_method_family(none).",selector]];
                }else line=HDMethod(method_getName(methods[i]),NULL,methods[i],!metaclass,decoder,cls);
                // A malformed method entry can be skipped by HDMethod. It must not
                // suppress a property's required ARC getter declaration below.
                if(!line.length)continue;
                [declared addObject:selector];
                NSString *category=HDCategory(methods[i],name);
                // At the primary @end Clang creates property getters that are not
                // declared in that same container. Keep an existing getter here so
                // its recovered ARC attributes apply before any later categories.
                if(category && propertyGetters[metaclass][selector]!=nil)
                    [out appendFormat:@"// Merged property getter; category %@ recovered from an exported implementation symbol.\n%@",category,line];
                else if(category){if(!categories[category])categories[category]=[NSMutableArray array];[categories[category] addObject:line];}
                else [out appendString:line];
            }
        }@finally{free(methods);}
        // A @dynamic property can have an explicit source getter declaration
        // with no runtime implementation. Preserve a declaration whose result
        // would be incompatible with init when the source family attribute is absent.
        for(NSString *getter in [propertyGetters[metaclass].allKeys sortedArrayUsingSelector:@selector(compare:)]){
            NSString *fallback=propertyGetters[metaclass][getter];
            if(fallback.length && ![declared containsObject:getter]){
                NSString *reason=[seen containsObject:getter]?@"runtime method signature was omitted":@"no runtime method entry";
                [out appendFormat:@"// Getter declaration recovered from property metadata; %@.\n%@",reason,fallback];
                [decoder warn:[NSString stringWithFormat:@"Property getter %@ has an incompatible init-family result and %@; used objc_method_family(none).",getter,reason]];
            }
        }
    }
    [out appendString:@"@end\n"];
    for(NSString *category in [categories.allKeys sortedArrayUsingSelector:@selector(compare:)]){
        [out appendFormat:@"\n// Category name recovered from an exported implementation symbol.\n@interface %@ (%@)\n%@\n@end\n",name,category,[categories[category] componentsJoinedByString:@""]];
    }
    return out;
}
static NSDictionary *HDGenerateHeadersBody(NSString *image,NSString *directory,HDTypeDecoder *decoder,NSError **error) {
    [decoder checkpoint];
    const char *imagePath=image.UTF8String;
    if(!imagePath || !*imagePath){if(error)*error=HDError(65,@"Expected a nonempty UTF-8 image path.");return nil;}
    if(getuid()!=HD_MOBILE_UID || geteuid()!=HD_MOBILE_UID || getgid()!=HD_MOBILE_GID || getegid()!=HD_MOBILE_GID){if(error)*error=HDError(77,@"Header generation requires mobile:mobile credentials.");return nil;}
    if(!HDPrepareOutputDirectory(directory,error))return nil;
    NSMutableDictionary *bodies=[NSMutableDictionary dictionary],*protocols=[NSMutableDictionary dictionary];
    // Class objects are runtime-owned. Retaining one through ARC or a Foundation
    // container can send +retain and enter its +initialize (UIKit may wait for
    // the main thread). Keep only inert pointers and use runtime C APIs below.
    NSMutableArray *skipped=[NSMutableArray array];NSMutableDictionary<NSString *,NSValue *> *classes=[NSMutableDictionary dictionary];
    unsigned count=0;const char **names=objc_copyClassNamesForImage(imagePath,&count);
    // These copied inventories are C allocations. ARC does not release them
    // when a cooperative deadline or metadata exception unwinds a scan.
    @try{
        if(count>1000000)[decoder warn:@"Image class inventory exceeds 1000000 entries; remaining classes were omitted."];
        for(unsigned i=0;names && i<MIN(count,1000000u);i++){
            [decoder checkpoint];
            NSString *name=HDString(names[i]);
            if(!HDClassIdentifier(name)||[name hasPrefix:@"_Tt"]||[name hasPrefix:@"$s"]){
                [skipped addObject:HDDemangle(name)?:name];
                if(HDIdentifier(name) && !HDClassIdentifier(name))[decoder warn:[NSString stringWithFormat:@"Class name '%@' is a language keyword or conflicts with a generated preamble name; skipped.",name]];
                continue;
            }
            Class __unsafe_unretained cls=objc_lookUpClass(names[i]);if(cls)classes[name]=[NSValue valueWithPointer:(__bridge const void *)cls];
        }
    }@finally{free(names);}
    NSSet *local=[NSSet setWithArray:classes.allKeys];
    for(NSString *name in [classes.allKeys sortedArrayUsingSelector:@selector(compare:)]){
        @autoreleasepool {@try{
            [decoder checkpoint];
            Class __unsafe_unretained cls=(__bridge Class)[classes[name] pointerValue];
            bodies[HDHeaderFile(name,@".h")]=HDClassHeader(cls,decoder,protocols,local);
        }@catch(NSException *exception){if([exception.name isEqualToString:@"HDMetadataDeadline"])@throw;[skipped addObject:name];[decoder warn:HDComment(exception.reason?:@"Class metadata exception.")];}}
    }
    unsigned externalCount=0;Class __unsafe_unretained *external=objc_copyClassList(&externalCount);
    @try{
        if(externalCount>1000000)[decoder warn:@"Global class inventory exceeds 1000000 entries; the category scan was truncated."];
        for(unsigned i=0;external && i<MIN(externalCount,1000000u);i++){
            [decoder checkpoint];
            NSString *name=HDString(class_getName(external[i]));if([local containsObject:name])continue;
            @autoreleasepool {@try{
                NSString *body=HDExternalCategories(external[i],imagePath,decoder);
                if(body)bodies[HDHeaderFile(name,@"+Categories.h")]=body;
            }@catch(NSException *exception){if([exception.name isEqualToString:@"HDMetadataDeadline"])@throw;[decoder warn:HDComment(exception.reason?:@"Category metadata exception.")];}}
        }
    }@finally{free(external);}
    // Adopted protocols plus protocols physically residing in this image, where dladdr can attribute them.
    Protocol *__unsafe_unretained *all=objc_copyProtocolList(&count);
    @try{
        if(count>1000000)[decoder warn:@"Global protocol inventory exceeds 1000000 entries; the image protocol scan was truncated."];
        for(unsigned i=0;all && i<MIN(count,1000000u);i++){
            [decoder checkpoint];
            Dl_info info={0};if(dladdr((__bridge const void *)all[i],&info) && info.dli_fname && strcmp(info.dli_fname,imagePath)==0)HDCollectProtocol(all[i],protocols,0,decoder);
        }
    }@finally{free(all);}
    // Types can refer to unadopted protocols. Resolve those too, to a bounded fixed point.
    NSMutableSet *processed=[NSMutableSet set];
    for(NSUInteger pass=0;pass<64;pass++){
        for(NSString *name in decoder.protocols.allObjects)HDCollectProtocol(objc_getProtocol(name.UTF8String),protocols,0,decoder);
        NSMutableSet *pending=[NSMutableSet setWithArray:protocols.allKeys];[pending minusSet:processed];if(!pending.count)break;
        for(NSString *name in [pending.allObjects sortedArrayUsingSelector:@selector(compare:)]){
            @try{bodies[HDHeaderFile(name,@"-Protocol.h")]=HDProtocolHeader(protocols[name],decoder);}
            @catch(NSException *exception){
                if([exception.name isEqualToString:@"HDMetadataDeadline"])@throw;
                if(error)*error=HDError(70,[NSString stringWithFormat:@"Cannot generate required protocol %@: %@",name,HDComment(exception.reason?:@"Metadata exception")]);return nil;
            }
            [processed addObject:name];
        }
    }
    // Every import emitted for an adopted protocol must resolve to a generated file.
    // A bounded traversal may stop at deep/corrupt metadata; never publish broken imports.
    for(NSString *name in protocols){
        [decoder checkpoint];
        if(!bodies[HDHeaderFile(name,@"-Protocol.h")]){
            if(error)*error=HDError(65,@"Protocol dependency traversal exceeded its limit.");return nil;
        }
    }
    for(NSString *file in bodies){
        NSString *missing=nil;
        @autoreleasepool {
            // Drain auxiliary line/substrings per file. The output bodies
            // themselves must stay alive until dependency checks finish.
            for(NSString *line in [bodies[file] componentsSeparatedByString:@"\n"]){
                [decoder checkpoint];
                if(![line hasPrefix:@"#import \""] || ![line hasSuffix:@"\""])continue;
                NSString *dependency=[line substringWithRange:NSMakeRange(9,line.length-10)];
                if(!bodies[dependency]){missing=dependency;break;}
            }
        }
        if(missing){if(error)*error=HDError(65,[NSString stringWithFormat:@"Cannot resolve generated header dependency %@ of %@.",missing,file]);return nil;}
    }
    NSString *structs=[HDSafeName(image.lastPathComponent) stringByAppendingString:@"-Structs.h"];
    NSArray<NSString *> *bodyFiles=[bodies.allKeys sortedArrayUsingSelector:@selector(compare:)];
    NSDictionary<NSString *,NSString *> *renamed=HDUniqueHeaderFiles([bodyFiles arrayByAddingObject:structs],decoder);
    structs=renamed[structs]?:structs;
    NSMutableString *preamble=[NSMutableString stringWithFormat:@"// HeaderDump %s — %@\n// Runtime metadata: category properties may be merged; private superclasses need their headers.\n#pragma once\n#import \"%@\"\n",HD_VERSION,HDComment(image),structs];
    for(NSString *name in [protocols.allKeys sortedArrayUsingSelector:@selector(compare:)]){[decoder checkpoint];[preamble appendFormat:@"@protocol %@;\n",name];}
    NSMutableArray<NSString *> *files=[NSMutableArray array];
    for(NSString *file in bodyFiles){
        [decoder checkpoint];
        NSString *mapped=renamed[file]?:file;NSError *failure=nil;BOOL wrote=NO;
        @autoreleasepool {
            NSString *text=[preamble stringByAppendingString:HDRemapHeaderImports(bodies[file],renamed,decoder)];
            wrote=HDWriteGeneratedHeader(text,mapped,directory,&failure);
        }
        // Complete autoreleasing NSError writeback into a strong local before
        // draining the pool, then publish the error to the caller outside it.
        if(!wrote){if(error)*error=failure;return nil;}
        [files addObject:mapped];
    }
    if(!HDWriteGeneratedHeader(decoder.structureHeader,structs,directory,error))return nil;
    [files addObject:structs];
    NSDictionary *summary=@{@"image":image,@"classes":@(classes.count),@"protocols":@(processed.count),@"headers":@(files.count),@"files":files,@"skippedSwiftOrInvalid":skipped,@"warnings":[NSOrderedSet orderedSetWithArray:decoder.warnings].array};
    // File writes and summary assembly can outlast the last metadata check.
    // Retain partial files for inspection, but never publish expired success.
    [decoder checkpoint];return summary;
}
NSDictionary *HDGenerateHeadersControlled(NSString *image,NSString *directory,BOOL (^shouldContinue)(void),NSError **error) {
    HDTypeDecoder *decoder=[HDTypeDecoder new];decoder.shouldContinue=shouldContinue;
    @try{return HDGenerateHeadersBody(image,directory,decoder,error);}
    @catch(NSException *exception){
        if(![exception.name isEqualToString:@"HDMetadataDeadline"])@throw;
        if(error)*error=HDError(124,exception.reason);return nil;
    }
}
NSDictionary *HDGenerateHeaders(NSString *image,NSString *directory,NSError **error) {
    return HDGenerateHeadersControlled(image,directory,nil,error);
}
