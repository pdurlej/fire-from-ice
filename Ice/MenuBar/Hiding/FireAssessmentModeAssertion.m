//
//  FireAssessmentModeAssertion.m
//  Ice
//

#import "FireAssessmentModeAssertion.h"

#import <dlfcn.h>

static NSString *const FireAssessmentModeErrorDomain = @"FireAssessmentModeAssertion";

@protocol FireMBAssessmentModeConfiguration
- (instancetype)initWithAllowedSystemItems:(NSArray<NSNumber *> *)systemItems
                  allowedBundleIdentifiers:(NSArray<NSString *> *)bundleIdentifiers;
@end

@protocol FireMBAssessmentModeAssertion
- (void)activateWithConfiguration:(id)configuration completionHandler:(void (^)(NSError *_Nullable))completionHandler;
- (void)invalidate;
@end

@implementation FireAssessmentModeAssertion {
    id _assertion;
}

static Class ConfigurationClass;
static Class AssertionClass;

+ (BOOL)isAvailable {
    static BOOL available;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        const char *path = "/System/Library/PrivateFrameworks/MenuBarClientCore.framework/MenuBarClientCore";
        if (!dlopen(path, RTLD_NOW)) {
            return;
        }
        ConfigurationClass = NSClassFromString(@"MBAssessmentModeConfiguration");
        AssertionClass = NSClassFromString(@"MBAssessmentModeAssertion");
        available = [ConfigurationClass instancesRespondToSelector:@selector(initWithAllowedSystemItems:allowedBundleIdentifiers:)]
            && [AssertionClass instancesRespondToSelector:@selector(activateWithConfiguration:completionHandler:)]
            && [AssertionClass instancesRespondToSelector:@selector(invalidate)];
    });
    return available;
}

- (void)activateWithAllowedSystemItems:(NSArray<NSNumber *> *)systemItems
              allowedBundleIdentifiers:(NSArray<NSString *> *)bundleIdentifiers
                            completion:(void (^)(NSError *_Nullable))completion {
    __block BOOL finished = NO;
    void (^finish)(NSError *) = ^(NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!finished) {
                finished = YES;
                completion(error);
            }
        });
    };

    if (!FireAssessmentModeAssertion.isAvailable || _assertion) {
        finish([NSError errorWithDomain:FireAssessmentModeErrorDomain code:1 userInfo:nil]);
        return;
    }

    @try {
        id configuration = [(id<FireMBAssessmentModeConfiguration>)[ConfigurationClass alloc]
            initWithAllowedSystemItems:systemItems
              allowedBundleIdentifiers:bundleIdentifiers];
        _assertion = [[AssertionClass alloc] init];
        [(id<FireMBAssessmentModeAssertion>)_assertion activateWithConfiguration:configuration completionHandler:finish];
    } @catch (NSException *exception) {
        _assertion = nil;
        finish([NSError errorWithDomain:FireAssessmentModeErrorDomain
                                   code:2
                               userInfo:@{ NSLocalizedDescriptionKey: exception.reason ?: exception.name }]);
    }
}

- (void)invalidate {
    id<FireMBAssessmentModeAssertion> assertion = _assertion;
    _assertion = nil;
    @try {
        [assertion invalidate];
    } @catch (NSException *exception) {
        NSLog(@"Fire: invalidating the menu bar restriction threw %@", exception);
    }
}

- (void)dealloc {
    [self invalidate];
}

@end
