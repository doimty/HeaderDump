#pragma once
#include <dlfcn.h>
#import <objc/runtime.h>

// Import real declarations before substituting only the Mac fixture's symbol
// attribution and image inventory. Device builds never include this header.
int HDTestDladdr(const void *address,Dl_info *info);
void *HDTestDlopen(const char *path,int mode);
const char **HDTestCopyClassNamesForImage(const char *image,unsigned int *count);
#define dladdr HDTestDladdr
#define dlopen HDTestDlopen
#define objc_copyClassNamesForImage HDTestCopyClassNamesForImage
