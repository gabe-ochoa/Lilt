#import <AppKit/AppKit.h>
#import <Foundation/Foundation.h>
#import <ServiceManagement/ServiceManagement.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

@interface LiltStatusTarget : NSObject
@property (nonatomic, assign) int writeFd;
- (void)onClick:(id)sender;
@end

@implementation LiltStatusTarget
- (void)onClick:(id)sender {
    (void)sender;
    uint8_t byte = 1;
    if (self.writeFd >= 0) {
        ssize_t _ignored = write(self.writeFd, &byte, 1);
        (void)_ignored;
    }
}
@end

static NSStatusItem *g_status_item = nil;
static LiltStatusTarget *g_target = nil;
static int g_read_fd = -1;
static int g_write_fd = -1;
static NSString *g_last_icon = nil;
static NSString *g_last_value = nil;
static NSString *g_last_tooltip = nil;
static double g_last_width = -1.0;

int lilt_statusbar_init(void) {
    if (g_read_fd >= 0) return g_read_fd;
    int fds[2] = {-1, -1};
    if (pipe(fds) != 0) return -1;
    fcntl(fds[0], F_SETFL, O_NONBLOCK);
    fcntl(fds[1], F_SETFL, O_NONBLOCK);
    g_read_fd = fds[0];
    g_write_fd = fds[1];

    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];
        [app setActivationPolicy:NSApplicationActivationPolicyAccessory];

        g_target = [[LiltStatusTarget alloc] init];
        g_target.writeFd = g_write_fd;

        g_status_item = [[NSStatusBar systemStatusBar] statusItemWithLength:NSVariableStatusItemLength];
        NSStatusBarButton *btn = g_status_item.button;
        if (btn) {
            btn.target = g_target;
            btn.action = @selector(onClick:);
            btn.font = [NSFont monospacedDigitSystemFontOfSize:11.0 weight:NSFontWeightMedium];
            btn.imagePosition = NSImageLeading;
        }
    }
    return g_read_fd;
}

int lilt_statusbar_poll_click(void) {
    if (g_read_fd < 0) return 0;
    uint8_t buf[64];
    int clicks = 0;
    for (;;) {
        ssize_t n = read(g_read_fd, buf, sizeof(buf));
        if (n <= 0) break;
        clicks += (int)n;
    }
    return clicks > 0 ? 1 : 0;
}

void lilt_statusbar_update(const char *icon_name, const char *value_text, const char *tooltip, double width) {
    @autoreleasepool {
        if (!g_status_item || !g_status_item.button) return;
        NSStatusBarButton *btn = g_status_item.button;
        NSString *icon = icon_name ? [NSString stringWithUTF8String:icon_name] : @"cpu";
        NSString *val = value_text ? [NSString stringWithUTF8String:value_text] : @"–";
        NSString *tip = tooltip ? [NSString stringWithUTF8String:tooltip] : @"Lilt";

        if (![icon isEqualToString:g_last_icon] || width != g_last_width) {
            g_last_icon = icon;
            g_last_width = width;
            g_status_item.length = width > 0 ? width : NSVariableStatusItemLength;
            NSImage *img = [NSImage imageWithSystemSymbolName:icon accessibilityDescription:tip];
            btn.image = img;
        }
        if (![tip isEqualToString:g_last_tooltip]) {
            g_last_tooltip = tip;
            btn.toolTip = tip;
        }
        if (![val isEqualToString:g_last_value]) {
            g_last_value = val;
            btn.title = val;
            [btn setAccessibilityLabel:[NSString stringWithFormat:@"%@ %@", tip, val]];
        }
    }
}

// Returns the Cocoa bottom-left screen origin for anchoring the (panel_w x panel_h)
// FloatingPanel directly below the status bar item (matches NSWindow setFrameOrigin:).
// Returns 1 if anchored directly to the laid-out status bar button, 0 if top-right fallback.
int lilt_statusbar_anchor(double panel_w, double panel_h, double *out_x, double *out_y) {
    @autoreleasepool {
        NSScreen *scr = nil;
        NSRect screenRect = NSZeroRect;
        BOOL has_btn = NO;
        if (g_status_item && g_status_item.button && g_status_item.button.window) {
            NSStatusBarButton *btn = g_status_item.button;
            // Use the status item window's screen frame directly (avoids flipped button bounds inset).
            screenRect = btn.window.frame;
            scr = btn.window.screen ?: [NSScreen mainScreen];
            NSRect checkVf = scr ? scr.visibleFrame : NSMakeRect(0, 0, 1440, 875);
            // Guard against unpositioned NSStatusBarWindow before first run-loop turn.
            if (screenRect.size.width > 0.0 && screenRect.size.height > 0.0 &&
                screenRect.origin.y >= checkVf.origin.y + checkVf.size.height - 60.0) {
                has_btn = YES;
            }
        }
        if (!scr) {
            scr = [NSScreen mainScreen] ?: [[NSScreen screens] firstObject];
        }
        NSRect vf = scr ? scr.visibleFrame : NSMakeRect(0, 0, 1440, 875);
        double x;
        double y;
        if (has_btn) {
            double centerX = screenRect.origin.x + screenRect.size.width * 0.5;
            x = centerX - panel_w * 0.5;
            // Cocoa Y increases upward: anchor top edge 6pt below the menu bar.
            double barBottom = vf.origin.y + vf.size.height;
            if (screenRect.origin.y < barBottom) barBottom = screenRect.origin.y;
            y = barBottom - panel_h - 6.0;
        } else {
            x = vf.origin.x + vf.size.width - panel_w - 12.0;
            y = vf.origin.y + vf.size.height - panel_h - 6.0;
        }
        double minX = vf.origin.x + 8.0;
        double maxX = vf.origin.x + vf.size.width - panel_w - 8.0;
        if (maxX >= minX) {
            if (x < minX) x = minX;
            if (x > maxX) x = maxX;
        }
        double minY = vf.origin.y + 8.0;
        double maxY = vf.origin.y + vf.size.height - panel_h - 4.0;
        if (maxY >= minY) {
            if (y < minY) y = minY;
            if (y > maxY) y = maxY;
        }
        *out_x = x;
        *out_y = y;
        return has_btn ? 1 : 0;
    }
}

void lilt_copy_to_clipboard(const char *text) {
    if (!text) return;
    @autoreleasepool {
        NSString *s = [NSString stringWithUTF8String:text];
        NSPasteboard *pb = [NSPasteboard generalPasteboard];
        [pb clearContents];
        [pb setString:s forType:NSPasteboardTypeString];
    }
}

void lilt_haptic_align(void) {
    @autoreleasepool {
        [[NSHapticFeedbackManager defaultPerformer]
            performFeedbackPattern:NSHapticFeedbackPatternAlignment
                   performanceTime:NSHapticFeedbackPerformanceTimeNow];
    }
}

int lilt_open_activity_monitor(void) {
    @autoreleasepool {
        NSURL *url = [[NSWorkspace sharedWorkspace]
            URLForApplicationWithBundleIdentifier:@"com.apple.ActivityMonitor"];
        if (!url) return 0;
        NSWorkspaceOpenConfiguration *cfg = [NSWorkspaceOpenConfiguration configuration];
        [[NSWorkspace sharedWorkspace] openApplicationAtURL:url
                                              configuration:cfg
                                          completionHandler:^(NSRunningApplication *app, NSError *err) {
                                              (void)app; (void)err;
                                          }];
        return 1;
    }
}

int lilt_login_item_enabled(void) {
    @autoreleasepool {
        return SMAppService.mainAppService.status == SMAppServiceStatusEnabled ? 1 : 0;
    }
}

int lilt_toggle_login_item(void) {
    @autoreleasepool {
        SMAppService *svc = SMAppService.mainAppService;
        NSError *err = nil;
        if (svc.status == SMAppServiceStatusEnabled) {
            return [svc unregisterAndReturnError:&err] ? 0 : -1;
        } else if (svc.status == SMAppServiceStatusRequiresApproval) {
            [SMAppService openSystemSettingsLoginItems];
            return 2;
        } else {
            BOOL ok = [svc registerAndReturnError:&err];
            if (svc.status == SMAppServiceStatusRequiresApproval) {
                [SMAppService openSystemSettingsLoginItems];
                return 2;
            }
            return ok ? 1 : -1;
        }
    }
}

int lilt_prefs_get_bool(const char *key) {
    if (!key) return 0;
    @autoreleasepool {
        NSString *k = [NSString stringWithUTF8String:key];
        return [[NSUserDefaults standardUserDefaults] boolForKey:k] ? 1 : 0;
    }
}

void lilt_prefs_set_bool(const char *key, int value) {
    if (!key) return;
    @autoreleasepool {
        NSString *k = [NSString stringWithUTF8String:key];
        [[NSUserDefaults standardUserDefaults] setBool:(value != 0) forKey:k];
    }
}

int lilt_prefs_get_int(const char *key, int fallback) {
    if (!key) return fallback;
    @autoreleasepool {
        NSString *k = [NSString stringWithUTF8String:key];
        id obj = [[NSUserDefaults standardUserDefaults] objectForKey:k];
        if (!obj) return fallback;
        return (int)[[NSUserDefaults standardUserDefaults] integerForKey:k];
    }
}

void lilt_prefs_set_int(const char *key, int value) {
    if (!key) return;
    @autoreleasepool {
        NSString *k = [NSString stringWithUTF8String:key];
        [[NSUserDefaults standardUserDefaults] setInteger:value forKey:k];
    }
}

int lilt_format_clock(double epoch_s, char *out, int cap) {
    if (!out || cap <= 0) return 0;
    time_t sec = (time_t)epoch_s;
    struct tm lt;
    if (!localtime_r(&sec, &lt)) {
        out[0] = 0;
        return 0;
    }
    int n = snprintf(out, (size_t)cap, "%02d:%02d:%02d", lt.tm_hour, lt.tm_min, lt.tm_sec);
    return n > 0 ? n : 0;
}
