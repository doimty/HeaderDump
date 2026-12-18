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
void HDTestGeneratorFree(void *allocation);
#define dladdr HDTestDladdr
#define dlopen HDTestDlopen
#define objc_copyClassNamesForImage HDTestCopyClassNamesForImage
#define objc_copyClassList HDTestCopyClassList
#define objc_copyProtocolList HDTestCopyProtocolList
#define free HDTestGeneratorFree
