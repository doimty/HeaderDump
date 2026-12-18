#pragma once
#include <dlfcn.h>
#include <stdlib.h>
#import <Foundation/Foundation.h>
#import <objc/runtime.h>

// Import real declarations before substituting the Mac fixture's symbol
// attribution, inventory copies and allocation release. Device builds never
// include this header, and every unselected operation passes through unchanged.
int HDTestDladdr(const void *address,Dl_info *info);
void *HDTestDlopen(const char *path,int mode);
const char **HDTestCopyClassNamesForImage(const char *image,unsigned int *count);
Class __unsafe_unretained *HDTestCopyClassList(unsigned int *count);
Protocol *__unsafe_unretained *HDTestCopyProtocolList(unsigned int *count);
Protocol *__unsafe_unretained *HDTestClassCopyProtocolList(Class __unsafe_unretained cls,unsigned int *count);
Protocol *__unsafe_unretained *HDTestProtocolCopyProtocolList(Protocol *protocol,unsigned int *count);
Ivar *HDTestClassCopyIvarList(Class __unsafe_unretained cls,unsigned int *count);
objc_property_t *HDTestClassCopyPropertyList(Class __unsafe_unretained cls,unsigned int *count);
objc_property_attribute_t *HDTestPropertyCopyAttributeList(objc_property_t property,unsigned int *count);
Method *HDTestClassCopyMethodList(Class __unsafe_unretained cls,unsigned int *count);
objc_property_t *HDTestProtocolCopyPropertyList2(Protocol *protocol,unsigned int *count,BOOL required,BOOL instance);
struct objc_method_description *HDTestProtocolCopyMethodDescriptionList(Protocol *protocol,BOOL required,BOOL instance,unsigned int *count);
void HDTestGeneratorFree(void *allocation);
#define dladdr HDTestDladdr
#define dlopen HDTestDlopen
#define objc_copyClassNamesForImage HDTestCopyClassNamesForImage
#define objc_copyClassList HDTestCopyClassList
#define objc_copyProtocolList HDTestCopyProtocolList
#define class_copyProtocolList HDTestClassCopyProtocolList
#define protocol_copyProtocolList HDTestProtocolCopyProtocolList
#define class_copyIvarList HDTestClassCopyIvarList
#define class_copyPropertyList HDTestClassCopyPropertyList
#define property_copyAttributeList HDTestPropertyCopyAttributeList
#define class_copyMethodList HDTestClassCopyMethodList
#define protocol_copyPropertyList2 HDTestProtocolCopyPropertyList2
#define protocol_copyMethodDescriptionList HDTestProtocolCopyMethodDescriptionList
#define free HDTestGeneratorFree
