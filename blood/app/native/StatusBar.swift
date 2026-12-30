import AppKit
import ServiceManagement

// AppKit bridge for the Blood app. The @_cdecl names match
// blood/app/src/bridge.blood. Blood calls these from the main thread, without
// an autorelease pool.

private final class StatusTarget: NSObject {
    let writeFd: Int32
    init(writeFd: Int32) { self.writeFd = writeFd }

    @objc func onClick(_ sender: Any?) {
        var byte: UInt8 = 1
        _ = write(writeFd, &byte, 1)
    }
}

@MainActor private var statusItem: NSStatusItem?
@MainActor private var target: StatusTarget?
@MainActor private var readFd: Int32 = -1
@MainActor private var lastIcon: String?
@MainActor private var lastValue: String?
@MainActor private var lastTooltip: String?
@MainActor private var lastWidth = -1.0

@MainActor @_cdecl("lilt_statusbar_init")
public func statusbarInit() -> Int32 {
    if readFd >= 0 { return readFd }
    var fds: [Int32] = [-1, -1]
    guard pipe(&fds) == 0 else { return -1 }
    _ = fcntl(fds[0], F_SETFL, O_NONBLOCK)
    _ = fcntl(fds[1], F_SETFL, O_NONBLOCK)
    readFd = fds[0]

    autoreleasepool {
        NSApplication.shared.setActivationPolicy(.accessory)
        let clicks = StatusTarget(writeFd: fds[1])
        target = clicks // NSControl.target is weak.
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem = item
        if let button = item.button {
            button.target = clicks
            button.action = #selector(StatusTarget.onClick(_:))
            button.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
            button.imagePosition = .imageLeading
        }
    }
    return readFd
}

@MainActor @_cdecl("lilt_statusbar_poll_click")
public func statusbarPollClick() -> Int32 {
    guard readFd >= 0 else { return 0 }
    var buffer = [UInt8](repeating: 0, count: 64)
    var clicked = false
    while read(readFd, &buffer, buffer.count) > 0 { clicked = true }
    return clicked ? 1 : 0
}

@MainActor @_cdecl("lilt_statusbar_update")
public func statusbarUpdate(_ iconName: UnsafePointer<CChar>?, _ valueText: UnsafePointer<CChar>?,
                            _ tooltipText: UnsafePointer<CChar>?, _ width: Double) {
    autoreleasepool {
        guard let item = statusItem, let button = item.button else { return }
        let icon = iconName.map { String(cString: $0) } ?? "cpu"
        let value = valueText.map { String(cString: $0) } ?? "–"
        let tooltip = tooltipText.map { String(cString: $0) } ?? "Lilt"

        if icon != lastIcon || width != lastWidth {
            lastIcon = icon
            lastWidth = width
            item.length = width > 0 ? width : NSStatusItem.variableLength
            button.image = NSImage(systemSymbolName: icon, accessibilityDescription: tooltip)
        }
        if tooltip != lastTooltip {
            lastTooltip = tooltip
            button.toolTip = tooltip
        }
        if value != lastValue {
            lastValue = value
            button.title = " " + value
            button.setAccessibilityLabel("\(tooltip) \(value)")
        }
    }
}

// Writes the Cocoa bottom-left screen origin that puts the panel directly below
// the status item (matches NSWindow.setFrameOrigin). Returns 1 when anchored to
// the laid-out status bar button, 0 for the top-right fallback.
@MainActor @_cdecl("lilt_statusbar_anchor")
public func statusbarAnchor(_ panelW: Double, _ panelH: Double,
                            _ outX: UnsafeMutablePointer<Double>, _ outY: UnsafeMutablePointer<Double>) -> Int32 {
    autoreleasepool {
        let fallbackFrame = NSRect(x: 0, y: 0, width: 1440, height: 875)
        var screen: NSScreen?
        var anchor: NSRect?
        if let window = statusItem?.button?.window {
            // Use the status item window's screen frame directly (avoids flipped button bounds inset).
            let frame = window.frame
            screen = window.screen ?? NSScreen.main
            let visible = screen?.visibleFrame ?? fallbackFrame
            // Guard against an unpositioned status bar window before the first run-loop turn.
            if frame.width > 0, frame.height > 0, frame.minY >= visible.maxY - 60 { anchor = frame }
        }
        let visible = (screen ?? NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? fallbackFrame

        var x: Double
        var y: Double
        if let anchor {
            x = anchor.midX - panelW * 0.5
            // Cocoa Y increases upward: put the top edge 6pt below the menu bar.
            y = min(visible.maxY, anchor.minY) - panelH - 6
        } else {
            x = visible.maxX - panelW - 12
            y = visible.maxY - panelH - 6
        }
        let minX = visible.minX + 8, maxX = visible.maxX - panelW - 8
        if maxX >= minX { x = min(max(x, minX), maxX) }
        let minY = visible.minY + 8, maxY = visible.maxY - panelH - 4
        if maxY >= minY { y = min(max(y, minY), maxY) }
        outX.pointee = x
        outY.pointee = y
        return anchor == nil ? 0 : 1
    }
}

@_cdecl("lilt_copy_to_clipboard")
public func copyToClipboard(_ text: UnsafePointer<CChar>?) {
    guard let text else { return }
    autoreleasepool {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(String(cString: text), forType: .string)
    }
}

@MainActor @_cdecl("lilt_haptic_align")
public func hapticAlign() {
    autoreleasepool {
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }
}

@_cdecl("lilt_open_activity_monitor")
public func openActivityMonitor() -> Int32 {
    autoreleasepool {
        let workspace = NSWorkspace.shared
        guard let url = workspace.urlForApplication(withBundleIdentifier: "com.apple.ActivityMonitor") else { return 0 }
        workspace.openApplication(at: url, configuration: .init(), completionHandler: nil)
        return 1
    }
}

@_cdecl("lilt_login_item_enabled")
public func loginItemEnabled() -> Int32 {
    autoreleasepool { SMAppService.mainApp.status == .enabled ? 1 : 0 }
}

// Returns 0 = disabled, 1 = enabled, 2 = needs approval in System Settings, -1 = failed.
@_cdecl("lilt_toggle_login_item")
public func toggleLoginItem() -> Int32 {
    autoreleasepool {
        let service = SMAppService.mainApp
        switch service.status {
        case .enabled:
            return (try? service.unregister()) != nil ? 0 : -1
        case .requiresApproval:
            SMAppService.openSystemSettingsLoginItems()
            return 2
        default:
            let registered = (try? service.register()) != nil
            if service.status == .requiresApproval {
                SMAppService.openSystemSettingsLoginItems()
                return 2
            }
            return registered ? 1 : -1
        }
    }
}

@_cdecl("lilt_prefs_get_bool")
public func prefsGetBool(_ key: UnsafePointer<CChar>?) -> Int32 {
    guard let key else { return 0 }
    return autoreleasepool { UserDefaults.standard.bool(forKey: String(cString: key)) ? 1 : 0 }
}

@_cdecl("lilt_prefs_set_bool")
public func prefsSetBool(_ key: UnsafePointer<CChar>?, _ value: Int32) {
    guard let key else { return }
    autoreleasepool { UserDefaults.standard.set(value != 0, forKey: String(cString: key)) }
}

@_cdecl("lilt_prefs_get_int")
public func prefsGetInt(_ key: UnsafePointer<CChar>?, _ fallback: Int32) -> Int32 {
    guard let key else { return fallback }
    return autoreleasepool {
        let name = String(cString: key)
        guard UserDefaults.standard.object(forKey: name) != nil else { return fallback }
        return Int32(truncatingIfNeeded: UserDefaults.standard.integer(forKey: name))
    }
}

@_cdecl("lilt_prefs_set_int")
public func prefsSetInt(_ key: UnsafePointer<CChar>?, _ value: Int32) {
    guard let key else { return }
    autoreleasepool { UserDefaults.standard.set(Int(value), forKey: String(cString: key)) }
}

// Writes local HH:MM:SS and returns its length, or 0 if it does not fit.
@_cdecl("lilt_format_clock")
public func formatClock(_ epoch: Double, _ out: UnsafeMutablePointer<CChar>?, _ capacity: Int32) -> Int32 {
    guard let out, capacity > 0 else { return 0 }
    out.pointee = 0
    guard var seconds = time_t(exactly: epoch.rounded(.towardZero)) else { return 0 }
    var local = tm()
    guard localtime_r(&seconds, &local) != nil else { return 0 }
    return Int32(strftime(out, Int(capacity), "%H:%M:%S", &local))
}
