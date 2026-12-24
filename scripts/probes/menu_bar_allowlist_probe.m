// Checks, without Fire, whether macOS 27 still lets an app hide menu bar icons
// through the private assessment-mode allowlist. Run it after a macOS update.
//
//   clang -fobjc-arc -framework AppKit scripts/probes/menu_bar_allowlist_probe.m -o /tmp/menubar-probe
//   /tmp/menubar-probe list
//   /tmp/menubar-probe hide com.example.app
//
// `list` needs Accessibility permission for the terminal. `hide` conceals one
// app until you press Enter. The system lifts the restriction when the probe
// exits, even after kill -9.
//
// Written against Apple's framework only.

#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <dlfcn.h>
#import <objc/message.h>

static NSString *const FrameworkPath =
    @"/System/Library/PrivateFrameworks/MenuBarClientCore.framework/MenuBarClientCore";

static int listItems(void) {
    if (!AXIsProcessTrusted()) {
        printf("No Accessibility permission for this terminal, so no items can be read.\n");
        return 1;
    }
    NSMutableArray<NSArray *> *rows = [NSMutableArray array];
    for (NSRunningApplication *app in NSWorkspace.sharedWorkspace.runningApplications) {
        if (app.activationPolicy == NSApplicationActivationPolicyProhibited || !app.bundleIdentifier) {
            continue;
        }
        AXUIElementRef element = AXUIElementCreateApplication(app.processIdentifier);
        AXUIElementSetMessagingTimeout(element, 0.5);
        CFTypeRef bar = NULL;
        CFTypeRef children = NULL;
        if (AXUIElementCopyAttributeValue(element, CFSTR("AXExtrasMenuBar"), &bar) == kAXErrorSuccess && bar) {
            AXUIElementCopyAttributeValue(bar, kAXChildrenAttribute, &children);
        }
        for (id item in (__bridge NSArray *)children) {
            CFTypeRef value = NULL;
            CGPoint position = CGPointZero;
            if (AXUIElementCopyAttributeValue((__bridge AXUIElementRef)item, kAXPositionAttribute, &value) == kAXErrorSuccess) {
                AXValueGetValue(value, kAXValueTypeCGPoint, &position);
                CFRelease(value);
            }
            [rows addObject:@[@(position.x), app.bundleIdentifier]];
        }
        if (children) CFRelease(children);
        if (bar) CFRelease(bar);
        CFRelease(element);
    }
    [rows sortUsingComparator:^(NSArray *a, NSArray *b) { return [a[0] compare:b[0]]; }];
    for (NSArray *row in rows) {
        printf("x=%5.0f  %s\n", [row[0] doubleValue], [row[1] UTF8String]);
    }
    printf("%lu items\n", (unsigned long)rows.count);
    return 0;
}

static int hide(NSString *target) {
    Class configurationClass = NSClassFromString(@"MBAssessmentModeConfiguration");
    Class assertionClass = NSClassFromString(@"MBAssessmentModeAssertion");
    printf("MBAssessmentModeConfiguration: %s\n", configurationClass ? "found" : "missing");
    printf("MBAssessmentModeAssertion: %s\n", assertionClass ? "found" : "missing");
    if (!configurationClass || !assertionClass) {
        return 1;
    }

    // Everything that isn't listed disappears, so list every running app.
    NSMutableSet<NSString *> *allowed = [NSMutableSet set];
    for (NSRunningApplication *app in NSWorkspace.sharedWorkspace.runningApplications) {
        if (app.bundleIdentifier) {
            [allowed addObject:app.bundleIdentifier];
        }
    }
    if (![allowed containsObject:target]) {
        printf("%s isn't running\n", target.UTF8String);
        return 1;
    }
    [allowed removeObject:target];

    id assertion = nil;
    @try {
        id configuration = ((id (*)(id, SEL, id, id))objc_msgSend)(
            [configurationClass alloc],
            NSSelectorFromString(@"initWithAllowedSystemItems:allowedBundleIdentifiers:"),
            @[@0, @1, @2, @3, @4, @5, @6, @7, @8],
            allowed.allObjects
        );
        assertion = [[assertionClass alloc] init];
        void (^completion)(NSError *) = ^(NSError *error) {
            printf("activation: %s\n", error ? error.description.UTF8String : "ok");
            printf("Press Enter to bring the icon back.\n");
        };
        ((void (*)(id, SEL, id, id))objc_msgSend)(
            assertion,
            NSSelectorFromString(@"activateWithConfiguration:completionHandler:"),
            configuration,
            completion
        );
    } @catch (NSException *exception) {
        printf("exception: %s\n", exception.description.UTF8String);
        return 1;
    }
    printf("hiding %s, allowing %lu apps\n", target.UTF8String, (unsigned long)allowed.count);

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
        getchar();
        dispatch_async(dispatch_get_main_queue(), ^{
            @try {
                ((void (*)(id, SEL))objc_msgSend)(assertion, NSSelectorFromString(@"invalidate"));
            } @catch (NSException *exception) {
                printf("exception: %s\n", exception.description.UTF8String);
            }
            printf("restored\n");
            exit(0);
        });
    });
    [NSApp run];
    return 0;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        setvbuf(stdout, NULL, _IONBF, 0);
        if (argc == 2 && strcmp(argv[1], "list") == 0) {
            return listItems();
        }
        if (argc == 3 && strcmp(argv[1], "hide") == 0) {
            [NSApplication sharedApplication];
            NSApp.activationPolicy = NSApplicationActivationPolicyAccessory;
            if (!dlopen(FrameworkPath.UTF8String, RTLD_NOW)) {
                printf("can't load %s\n", FrameworkPath.UTF8String);
                return 1;
            }
            return hide(@(argv[2]));
        }
        fprintf(stderr, "usage: %s list | hide <bundle-id>\n", argv[0]);
        return 2;
    }
}
