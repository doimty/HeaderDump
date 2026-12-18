#import "HDumpAssertion.h"
#import "HDumpFiles.h"
#import <dispatch/dispatch.h>
#import <objc/message.h>
#include <dlfcn.h>
#include <TargetConditionals.h>

@protocol HDProcessAssertionRuntime <NSObject>
- (instancetype)initWithExplanation:(NSString *)explanation target:(id)target attributes:(NSArray *)attributes;
- (BOOL)acquireWithError:(NSError **)error;
- (instancetype)initWithPID:(pid_t)pid flags:(unsigned int)flags reason:(unsigned int)reason name:(NSString *)name withHandler:(void (^)(BOOL))handler;
- (void)invalidate;
@end

void HDInvalidateProcessAssertion(id assertion) {
    @try{
        if([assertion respondsToSelector:@selector(invalidate)])[(id<HDProcessAssertionRuntime>)assertion invalidate];
    }@catch(NSException *exception){(void)exception;}
}

static id HDRunningBoardAssertion(pid_t pid) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{dlopen("/System/Library/PrivateFrameworks/RunningBoardServices.framework/RunningBoardServices",RTLD_NOW|RTLD_LOCAL);});
    id<HDProcessAssertionRuntime> assertion=nil;BOOL acquired=NO;
    @try{
        Class assertionClass=NSClassFromString(@"RBSAssertion"),targetClass=NSClassFromString(@"RBSTarget"),attributeClass=NSClassFromString(@"RBSDomainAttribute");
        SEL targetSelector=sel_registerName("targetWithPid:"),attributeSelector=sel_registerName("attributeWithDomain:name:");
        if(![assertionClass respondsToSelector:@selector(alloc)] || ![targetClass respondsToSelector:targetSelector] || ![attributeClass respondsToSelector:attributeSelector])return nil;
        id target=((id(*)(id,SEL,pid_t))objc_msgSend)(targetClass,targetSelector,pid);
        id attribute=((id(*)(id,SEL,id,id))objc_msgSend)(attributeClass,attributeSelector,@"com.apple.common",@"FinishTaskUnbounded");
        if(!target || !attribute)return nil;
        assertion=[assertionClass alloc];
        if(![assertion respondsToSelector:@selector(initWithExplanation:target:attributes:)] || ![assertion respondsToSelector:@selector(acquireWithError:)] || ![assertion respondsToSelector:@selector(invalidate)])return nil;
        assertion=[assertion initWithExplanation:@"HeaderDump runtime metadata export" target:target attributes:@[attribute]];
        if(![assertion respondsToSelector:@selector(acquireWithError:)] || ![assertion respondsToSelector:@selector(invalidate)])return nil;
        NSError *error=nil;acquired=[assertion acquireWithError:&error];
        return acquired?assertion:nil;
    }@catch(NSException *exception){(void)exception;return nil;}
    @finally{if(!acquired)HDInvalidateProcessAssertion(assertion);}
}

static id HDLegacyProcessAssertion(pid_t pid) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        dlopen("/System/Library/PrivateFrameworks/AssertionServices.framework/AssertionServices",RTLD_NOW|RTLD_LOCAL);
        if(!NSClassFromString(@"BKSProcessAssertion"))dlopen("/System/Library/PrivateFrameworks/BackBoardServices.framework/BackBoardServices",RTLD_NOW|RTLD_LOCAL);
    });
    id<HDProcessAssertionRuntime> assertion=nil;BOOL acquired=NO;
    @try{
        Class assertionClass=NSClassFromString(@"BKSProcessAssertion");
        if(![assertionClass respondsToSelector:@selector(alloc)])return nil;
        assertion=[assertionClass alloc];
        if(![assertion respondsToSelector:@selector(initWithPID:flags:reason:name:withHandler:)] || ![assertion respondsToSelector:@selector(invalidate)])return nil;
        dispatch_semaphore_t done=dispatch_semaphore_create(0);__block BOOL granted=NO;
        assertion=[assertion initWithPID:pid flags:1u|2u|4u reason:10 name:@"HeaderDump runtime metadata export" withHandler:^(BOOL valid){granted=valid;dispatch_semaphore_signal(done);}];
        if(![assertion respondsToSelector:@selector(invalidate)])return nil;
        acquired=dispatch_semaphore_wait(done,dispatch_time(DISPATCH_TIME_NOW,NSEC_PER_SEC))==0 && granted;
        return acquired?assertion:nil;
    }@catch(NSException *exception){(void)exception;return nil;}
    @finally{if(!acquired)HDInvalidateProcessAssertion(assertion);}
}

id HDCreateProcessAssertion(pid_t pid) {
#if !TARGET_OS_IPHONE
    // Mac host regressions exercise the supervisor without RunningBoard; stay silent there.
    (void)pid;return nil;
#endif
    id assertion=pid>0?HDRunningBoardAssertion(pid):nil;
    if(!assertion && pid>0)assertion=HDLegacyProcessAssertion(pid);
    if(!assertion){
        FILE *status=HDStatusStream();
        fprintf(status,"WARN Cannot acquire a keep-alive assertion for PID %d; runtime export will continue in the background.\n",pid);
        fflush(status);
    }
    return assertion;
}
