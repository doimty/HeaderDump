#import "HDHeaderGenerator.h"
#import "HDTypeDecoder.h"
#import "HDumpFiles.h"
#import <objc/runtime.h>
#include <dlfcn.h>
#include <stdlib.h>

static NSString *HDString(const char *p) {return p?[NSString stringWithUTF8String:p]?:@"":@"";}
static NSString *HDProperty(objc_property_t property,HDTypeDecoder *decoder,BOOL classProperty) {
    NSString *name=HDString(property_getName(property));if(!HDIdentifier(name))return @"";
    unsigned count=0;objc_property_attribute_t *attrs=property_copyAttributeList(property,&count);
    NSMutableArray *flags=[NSMutableArray array];HDType *type=[HDType new];BOOL dynamic=NO;
    if(classProperty)[flags addObject:@"class"];
    for(unsigned i=0;attrs && i<MIN(count,256u);i++){
        NSString *key=HDString(attrs[i].name),*value=HDString(attrs[i].value);
        if([key isEqualToString:@"T"])type=[decoder decode:attrs[i].value];
        else if([key isEqualToString:@"R"])[flags addObject:@"readonly"];
        else if([key isEqualToString:@"C"])[flags addObject:@"copy"];
        else if([key isEqualToString:@"&"])[flags addObject:@"strong"];
        else if([key isEqualToString:@"W"])[flags addObject:@"weak"];
        else if([key isEqualToString:@"N"])[flags addObject:@"nonatomic"];
        else if([key isEqualToString:@"G"] && HDIdentifier(value))[flags addObject:[@"getter=" stringByAppendingString:value]];
        else if([key isEqualToString:@"S"] && [value hasSuffix:@":"] && HDIdentifier([value substringToIndex:value.length-1]))[flags addObject:[@"setter=" stringByAppendingString:value]];
        else if([key isEqualToString:@"D"])dynamic=YES;
    }
    free(attrs);
    return [NSString stringWithFormat:@"@property%@ %@;%@\n",flags.count?[NSString stringWithFormat:@" (%@)",[flags componentsJoinedByString:@", "]]:@"",[type declaration:name],dynamic?@" // @dynamic":@""];
}
static NSString *HDMethod(SEL sel,const char *encoding,Method method,BOOL instance,HDTypeDecoder *decoder) {
    NSString *selector=HDString(sel_getName(sel));
    NSArray *labels=[selector componentsSeparatedByString:@":"];
    NSUInteger arguments=labels.count-1;
    if(!selector.length || arguments>256 || (arguments && ![selector hasSuffix:@":"]))return @"";
    for(NSUInteger i=0;i<(arguments?:1);i++)if(!HDIdentifier(labels[i]))return @"";
    NSMethodSignature *signature=nil;
    if(!method && encoding && strnlen(encoding,65536)<65536){@try{signature=[NSMethodSignature signatureWithObjCTypes:encoding];}@catch(NSException *exception){[decoder.warnings addObject:@"Invalid protocol method signature."];}}
    unsigned actual=method?method_getNumberOfArguments(method):(unsigned)signature.numberOfArguments;
    if(actual!=arguments+2){[decoder.warnings addObject:[@"Inconsistent signature for " stringByAppendingString:selector]];return @"";}
    char *ret=method?method_copyReturnType(method):NULL;
    HDType *result=[decoder decode:method?ret:signature.methodReturnType];free(ret);
    NSMutableString *line=[NSMutableString stringWithFormat:@"%c (%@)",instance?'-':'+',result.abstractType];
    if(!arguments)[line appendString:selector];
    for(NSUInteger i=0;i<arguments;i++){
        char *arg=method?method_copyArgumentType(method,(unsigned)i+2):NULL;
        HDType *type=[decoder decode:method?arg:[signature getArgumentTypeAtIndex:i+2]];free(arg);
        [line appendFormat:@"%@%@:(%@)arg%lu",i?@" ":@"",labels[i],type.abstractType,(unsigned long)i+1];
    }
    [line appendString:@";\n"];return line;
}
static NSString *HDCategory(Method method,NSString *className) {
    Dl_info info={0};if(!dladdr((const void *)method_getImplementation(method),&info) || !info.dli_sname)return nil;
    NSString *symbol=HDString(info.dli_sname);
    NSString *prefix=[NSString stringWithFormat:@"[%@(",className];NSRange start=[symbol rangeOfString:prefix];
    if(start.location==NSNotFound)return nil;
    NSString *tail=[symbol substringFromIndex:NSMaxRange(start)];NSRange end=[tail rangeOfString:@")"];
    if(end.location==NSNotFound)return nil;
    NSString *name=[tail substringToIndex:end.location];return HDIdentifier(name)?name:nil;
}
static NSArray<NSString *> *HDAdoptions(Protocol *__unsafe_unretained *protocols,unsigned count) {
    NSMutableArray *names=[NSMutableArray array];
    for(unsigned i=0;protocols && i<MIN(count,65536u);i++){NSString *name=HDString(protocol_getName(protocols[i]));if(HDIdentifier(name))[names addObject:name];}
    return [names sortedArrayUsingSelector:@selector(compare:)];
}
static NSString *HDAdoptString(NSArray *names){return names.count?[NSString stringWithFormat:@" <%@>",[names componentsJoinedByString:@", "]]:@"";}
static void HDCollectProtocol(Protocol *p,NSMutableDictionary *all,NSUInteger depth) {
    if(!p || depth>64)return;NSString *name=HDString(protocol_getName(p));if(!HDIdentifier(name)||all[name])return;
    all[name]=p;unsigned count=0;Protocol *__unsafe_unretained *parents=protocol_copyProtocolList(p,&count);
    for(unsigned i=0;parents && i<MIN(count,65536u);i++)HDCollectProtocol(parents[i],all,depth+1);free(parents);
}
static NSString *HDProtocolHeader(Protocol *p,HDTypeDecoder *decoder) {
    unsigned count=0;Protocol *__unsafe_unretained *parents=protocol_copyProtocolList(p,&count);
    NSArray *adopt=HDAdoptions(parents,count);free(parents);
    NSMutableString *out=[NSMutableString stringWithFormat:@"@protocol %@%@\n",HDString(protocol_getName(p)),HDAdoptString(adopt)];
    for(unsigned required=0;required<2;required++){
        [out appendString:required?@"@required\n":@"@optional\n"];
        for(unsigned instance=0;instance<2;instance++){
            objc_property_t *properties=protocol_copyPropertyList2(p,&count,required,instance);
            for(unsigned i=0;properties && i<MIN(count,65536u);i++)[out appendString:HDProperty(properties[i],decoder,!instance)];free(properties);
            struct objc_method_description *methods=protocol_copyMethodDescriptionList(p,required,instance,&count);
            for(unsigned i=0;methods && i<MIN(count,65536u);i++)if(methods[i].name)[out appendString:HDMethod(methods[i].name,methods[i].types,NULL,instance,decoder)];free(methods);
        }
    }
    [out appendString:@"@end\n"];return out;
}
static NSString *HDClassHeader(Class cls,HDTypeDecoder *decoder,NSMutableDictionary *protocols,NSSet *localClasses) {
    NSString *name=HDString(class_getName(cls));Class superClass=class_getSuperclass(cls);NSString *superName=HDString(class_getName(superClass));
    NSMutableString *out=[NSMutableString string];
    if(superClass && [localClasses containsObject:superName])[out appendFormat:@"#import \"%@.h\"\n",superName];
    else if(superClass && ![superName isEqualToString:@"NSObject"] && ![superName isEqualToString:@"NSProxy"])[out appendFormat:@"// Import the declaring image's header for superclass %@ before using this file.\n",HDComment(superName)];
    unsigned count=0;Protocol *__unsafe_unretained *ps=class_copyProtocolList(cls,&count);
    NSArray *adopt=HDAdoptions(ps,count);
    for(unsigned i=0;ps && i<MIN(count,65536u);i++)HDCollectProtocol(ps[i],protocols,0);free(ps);
    [out appendFormat:@"@interface %@%@%@\n",name,superClass?[NSString stringWithFormat:@" : %@",superName]:@"",HDAdoptString(adopt)];
    Ivar *ivars=class_copyIvarList(cls,&count);
    if(ivars && count)[out appendString:@"{\n@protected\n"];
    for(unsigned i=0;ivars && i<MIN(count,65536u);i++){
        NSString *ivar=HDString(ivar_getName(ivars[i]));if(!HDIdentifier(ivar))continue;
        HDType *type=[decoder decode:ivar_getTypeEncoding(ivars[i])];
        [out appendFormat:@"    %@; // offset %td\n",[type declaration:ivar],ivar_getOffset(ivars[i])];
    }
    if(ivars && count)[out appendString:@"}\n"];free(ivars);
    for(unsigned metaclass=0;metaclass<2;metaclass++){
        objc_property_t *properties=class_copyPropertyList(metaclass?object_getClass(cls):cls,&count);
        for(unsigned i=0;properties && i<MIN(count,65536u);i++)[out appendString:HDProperty(properties[i],decoder,metaclass)];free(properties);
    }
    NSMutableDictionary<NSString *,NSMutableArray<NSString *> *> *categories=[NSMutableDictionary dictionary];
    for(unsigned metaclass=0;metaclass<2;metaclass++){
        Method *methods=class_copyMethodList(metaclass?object_getClass(cls):cls,&count);
        NSMutableSet *seen=[NSMutableSet set];
        for(unsigned i=0;methods && i<MIN(count,65536u);i++){
            NSString *selector=HDString(sel_getName(method_getName(methods[i])));if([seen containsObject:selector])continue;[seen addObject:selector];
            NSString *line=HDMethod(method_getName(methods[i]),NULL,methods[i],!metaclass,decoder);
            NSString *category=HDCategory(methods[i],name);
            if(category){if(!categories[category])categories[category]=[NSMutableArray array];[categories[category] addObject:line];}
            else [out appendString:line];
        }free(methods);
    }
    [out appendString:@"@end\n"];
    for(NSString *category in [categories.allKeys sortedArrayUsingSelector:@selector(compare:)]){
        [out appendFormat:@"\n// Category name recovered from an exported implementation symbol.\n@interface %@ (%@)\n%@\n@end\n",name,category,[categories[category] componentsJoinedByString:@""]];
    }
    return out;
}
NSDictionary *HDGenerateHeaders(NSString *image,NSString *directory,NSError **error) {
    if(geteuid()!=HD_MOBILE_UID){if(error)*error=HDError(77,@"Header generation requires mobile credentials.");return nil;}
    NSFileManager *fm=NSFileManager.defaultManager;
    if(![fm createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:@{NSFilePosixPermissions:@0755} error:error])return nil;
    HDTypeDecoder *decoder=[HDTypeDecoder new];NSMutableDictionary *bodies=[NSMutableDictionary dictionary],*protocols=[NSMutableDictionary dictionary];
    NSMutableArray *skipped=[NSMutableArray array];NSMutableDictionary<NSString *,id> *classes=[NSMutableDictionary dictionary];
    unsigned count=0;const char **names=objc_copyClassNamesForImage(image.UTF8String,&count);
    for(unsigned i=0;names && i<MIN(count,1000000u);i++){
        NSString *name=HDString(names[i]);
        if(!HDIdentifier(name)||[name hasPrefix:@"_Tt"]||[name hasPrefix:@"$s"]){[skipped addObject:HDDemangle(name)?:name];continue;}
        Class cls=objc_lookUpClass(names[i]);if(cls)classes[name]=cls;
    }free(names);
    NSSet *local=[NSSet setWithArray:classes.allKeys];
    for(NSString *name in [classes.allKeys sortedArrayUsingSelector:@selector(compare:)]){
        @autoreleasepool {@try{bodies[[name stringByAppendingString:@".h"]]=HDClassHeader(classes[name],decoder,protocols,local);}@catch(NSException *exception){[skipped addObject:name];[decoder.warnings addObject:HDComment(exception.reason?:@"Class metadata exception.")];}}
    }
    // Adopted protocols plus protocols physically residing in this image, where dladdr can attribute them.
    Protocol *__unsafe_unretained *all=objc_copyProtocolList(&count);
    for(unsigned i=0;all && i<MIN(count,1000000u);i++){
        Dl_info info={0};if(dladdr((__bridge const void *)all[i],&info) && [HDString(info.dli_fname) isEqualToString:image])HDCollectProtocol(all[i],protocols,0);
    }free(all);
    // Types can refer to unadopted protocols. Resolve those too, to a bounded fixed point.
    NSMutableSet *processed=[NSMutableSet set];
    for(NSUInteger pass=0;pass<64;pass++){
        for(NSString *name in decoder.protocols.allObjects)HDCollectProtocol(objc_getProtocol(name.UTF8String),protocols,0);
        NSMutableSet *pending=[NSMutableSet setWithArray:protocols.allKeys];[pending minusSet:processed];if(!pending.count)break;
        for(NSString *name in [pending.allObjects sortedArrayUsingSelector:@selector(compare:)]){bodies[[name stringByAppendingString:@"-Protocol.h"]]=HDProtocolHeader(protocols[name],decoder);[processed addObject:name];}
    }
    NSString *structs=[HDSafeName(image.lastPathComponent) stringByAppendingString:@"-Structs.h"];
    NSMutableString *preamble=[NSMutableString stringWithFormat:@"// HeaderDump %s — %@\n// Runtime metadata: category properties may be merged; private superclasses need their headers.\n#pragma once\n#import <Foundation/Foundation.h>\n#import \"%@\"\n",HD_VERSION,HDComment(image),structs];
    for(NSString *name in [protocols.allKeys sortedArrayUsingSelector:@selector(compare:)])[preamble appendFormat:@"@protocol %@;\n",name];
    for(NSString *file in [bodies.allKeys sortedArrayUsingSelector:@selector(compare:)]){
        NSString *text=[preamble stringByAppendingString:bodies[file]];
        if(![text writeToFile:[directory stringByAppendingPathComponent:file] atomically:YES encoding:NSUTF8StringEncoding error:error])return nil;
    }
    if(![[decoder structureHeader] writeToFile:[directory stringByAppendingPathComponent:structs] atomically:YES encoding:NSUTF8StringEncoding error:error])return nil;
    return @{@"image":image,@"classes":@(classes.count),@"protocols":@(processed.count),@"headers":@(bodies.count+1),@"skippedSwiftOrInvalid":skipped,@"warnings":[NSOrderedSet orderedSetWithArray:decoder.warnings].array};
}
