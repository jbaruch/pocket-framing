#import <Cocoa/Cocoa.h>
#import <fcntl.h>
#import <sys/file.h>
#import <unistd.h>
#import "Camera.h"
#import "FramingMonitor.h"

static NSString *const ShowFramingWindow = @"local.pocket-framing.show-window";

@interface PocketApp : NSObject <NSApplicationDelegate>
@end
@implementation PocketApp {
    NSWindow *_window;
    NSStatusItem *_item;
    NSTextField *_status, *_values;
    NSButton *_save, *_restore;
    NSMenuItem *_restoreItem;
    FramingMonitor *_monitor;
    uint64_t _session;
}
static NSTextField *Label(NSString *text, NSFont *font, NSColor *color) {
    NSTextField *label=[NSTextField wrappingLabelWithString:text];
    label.font=font; label.textColor=color;
    return label;
}
- (void)applicationDidFinishLaunching:(NSNotification *)note {
    [self buildWindow];
    [NSDistributedNotificationCenter.defaultCenter addObserver:self selector:@selector(showWindow:)
        name:ShowFramingWindow object:nil suspensionBehavior:NSNotificationSuspensionBehaviorDeliverImmediately];
    _item=[NSStatusBar.systemStatusBar statusItemWithLength:NSSquareStatusItemLength];
    NSImage *icon=[NSImage imageWithSystemSymbolName:@"viewfinder" accessibilityDescription:@"Pocket Framing"];
    if (icon) _item.button.image=icon; else _item.button.title=@"4P";
    _item.button.toolTip=@"Pocket Framing";
    NSMenu *menu=[[NSMenu alloc] initWithTitle:@"Pocket Framing"];
    NSMenuItem *open=[menu addItemWithTitle:@"Open Pocket Framing…" action:@selector(showWindow:) keyEquivalent:@""];
    open.target=self;
    _restoreItem=[menu addItemWithTitle:@"Restore Saved Framing" action:@selector(restore:) keyEquivalent:@""];
    _restoreItem.target=self; _restoreItem.enabled=NO;
    [menu addItem:NSMenuItem.separatorItem];
    [menu addItemWithTitle:@"Quit Pocket Framing" action:@selector(terminate:) keyEquivalent:@"q"].target=NSApp;
    menu.autoenablesItems=NO; _item.menu=menu;
    NSURL *base=[NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
    NSURL *url=[[base URLByAppendingPathComponent:@"Pocket Framing" isDirectory:YES] URLByAppendingPathComponent:@"framing.json"];
    _monitor=[[FramingMonitor alloc] initWithPresetURL:url update:^(NSString *status, NSDictionary *saved, uint64_t session, BOOL busy) {
        self->_session=session;
        self->_status.stringValue=status;
        self->_values.stringValue=saved?DescribeFraming(saved):@"No framing saved yet";
        self->_save.enabled=session!=0 && !busy;
        self->_save.title=saved?@"Replace Saved Framing":@"Save Current Framing";
        self->_restore.enabled=session!=0 && saved && !busy;
        self->_restoreItem.enabled=self->_restore.enabled;
        self->_item.button.toolTip=[@"Pocket Framing · " stringByAppendingString:status];
    }];
    [_monitor start];
    if (![NSProcessInfo.processInfo.arguments containsObject:@"--background"]) [self showWindow:nil];
}
- (void)buildWindow {
    _window=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,480,228)
        styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskMiniaturizable
        backing:NSBackingStoreBuffered defer:NO];
    _window.title=@"Pocket Framing"; _window.releasedWhenClosed=NO; [_window center];
    NSView *view=_window.contentView;
    NSTextField *heading=Label(@"Saved framing",[NSFont boldSystemFontOfSize:20],NSColor.labelColor);
    _values=Label(@"Loading…",[NSFont monospacedDigitSystemFontOfSize:16 weight:NSFontWeightMedium],NSColor.labelColor);
    _status=Label(@"Connecting…",[NSFont systemFontOfSize:13],NSColor.secondaryLabelColor);
    _save=[NSButton buttonWithTitle:@"Save Current Framing" target:self action:@selector(save:)];
    _restore=[NSButton buttonWithTitle:@"Restore Now" target:self action:@selector(restore:)];
    _save.enabled=NO; _restore.enabled=NO;
    NSStackView *buttons=[NSStackView stackViewWithViews:@[_save,_restore]]; buttons.spacing=8;
    for (NSView *child in @[heading,_values,_status,buttons]) {
        child.translatesAutoresizingMaskIntoConstraints=NO; [view addSubview:child];
    }
    [NSLayoutConstraint activateConstraints:@[
        [heading.topAnchor constraintEqualToAnchor:view.topAnchor constant:22],
        [heading.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:24],
        [_values.topAnchor constraintEqualToAnchor:heading.bottomAnchor constant:12],
        [_values.leadingAnchor constraintEqualToAnchor:heading.leadingAnchor],
        [_status.topAnchor constraintEqualToAnchor:_values.bottomAnchor constant:13],
        [_status.leadingAnchor constraintEqualToAnchor:heading.leadingAnchor],
        [_status.trailingAnchor constraintEqualToAnchor:view.trailingAnchor constant:-24],
        [buttons.leadingAnchor constraintEqualToAnchor:heading.leadingAnchor],
        [buttons.bottomAnchor constraintEqualToAnchor:view.bottomAnchor constant:-20]
    ]];
}
- (void)showWindow:(id)sender {
    [NSApp activateIgnoringOtherApps:YES]; [_window makeKeyAndOrderFront:nil];
}
- (void)save:(id)sender { [_monitor saveSession:_session]; }
- (void)restore:(id)sender { [_monitor restoreSession:_session]; }
- (BOOL)applicationShouldHandleReopen:(NSApplication *)app hasVisibleWindows:(BOOL)visible {
    [self showWindow:nil]; return YES;
}
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)app { return NO; }
@end
int main(void) {
    @autoreleasepool {
        NSApplication *app=NSApplication.sharedApplication;
        [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
        NSURL *base = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory
                                                        inDomains:NSUserDomainMask].firstObject;
        NSURL *folder = [base URLByAppendingPathComponent:@"Pocket Framing" isDirectory:YES];
        NSError *error = nil;
        if (![NSFileManager.defaultManager createDirectoryAtURL:folder withIntermediateDirectories:YES
                                                    attributes:nil error:&error]) {
            NSLog(@"Could not open app support folder: %@", error.localizedDescription);
            return 1;
        }
        // LaunchServices and launchd can both start the executable at login or when Finder opens it.
        NSURL *lockURL = [folder URLByAppendingPathComponent:@"instance.lock"];
        int lock = open(lockURL.fileSystemRepresentation, O_CREAT | O_RDWR | O_CLOEXEC, 0600);
        if (lock < 0) return 1;
        if (flock(lock, LOCK_EX | LOCK_NB) != 0) {
            int reason = errno;
            close(lock);
            if (reason != EWOULDBLOCK) return 1;
            if (![NSProcessInfo.processInfo.arguments containsObject:@"--background"]) {
                [NSDistributedNotificationCenter.defaultCenter postNotificationName:ShowFramingWindow
                    object:nil userInfo:nil deliverImmediately:YES];
            }
            return 0;
        }
        PocketApp *delegate=[[PocketApp alloc] init]; app.delegate=delegate;
        [app run]; (void)delegate; close(lock);
    }
    return 0;
}
