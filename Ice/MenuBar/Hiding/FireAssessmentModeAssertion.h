//
//  FireAssessmentModeAssertion.h
//  Ice
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Restricts the macOS 27 menu bar to a list of allowed apps.
///
/// Wraps the private `MBAssessmentModeAssertion` from
/// `MenuBarClientCore.framework`. The system ties the restriction to this
/// process, so every icon comes back if Fire quits or crashes.
///
/// Written against Apple's framework only. Objective-C, because the private
/// calls can throw and Swift can't catch that.
NS_SWIFT_UI_ACTOR
@interface FireAssessmentModeAssertion : NSObject

/// Whether the framework, its classes and every method used here exist.
@property (class, readonly, getter=isAvailable) BOOL available;

/// Activates a restriction. The completion handler runs on the main queue,
/// exactly once, with `nil` on success.
- (void)activateWithAllowedSystemItems:(NSArray<NSNumber *> *)systemItems
              allowedBundleIdentifiers:(NSArray<NSString *> *)bundleIdentifiers
                            completion:(void (NS_SWIFT_UI_ACTOR ^)(NSError *_Nullable error))completion;

/// Lifts the restriction. Safe to call more than once.
- (void)invalidate;

@end

NS_ASSUME_NONNULL_END
