import SwiftUI
import ServiceManagement

final class Sampler: @unchecked Sendable {
    private let queue = DispatchQueue(label: "work.gabe.lilt.sampler", qos: .utility)
    private var previous: Reading?
    private var lastDate = Date.distantPast
    private var cadence = Cadence()
    private var panelOpen = false
    private var lastStart = DispatchTime.now()

    func setPanelOpen(_ open: Bool) {
        queue.async { [self] in
            panelOpen = open
            if open {
                timer?.schedule(deadline: lastStart + .seconds(Cadence.tick), leeway: .milliseconds(100))
            }
        }
    }

    private var timer: DispatchSourceTimer?
    func start(_ deliver: @escaping @MainActor @Sendable (Frame) -> Void) {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now())
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            lastStart = .now()
            var delay = Cadence.tick
            defer {
                self.timer?.schedule(deadline: lastStart + .seconds(delay), leeway: .milliseconds(200))
            }
            let traffic = Traffic.snapshot()
            let captured = ProcessInfo.processInfo.systemUptime
            var now = Reading.collect()
            now.traffic = traffic
            now.trafficTime = captured
            let date = Date()
            let gap = date.timeIntervalSince(lastDate)
            let frame = Frame(now, after: Cadence.validInterval.contains(gap) ? previous : nil, date: date)
            lastDate = date
            previous = now
            delay = cadence.delay(after: frame, panelOpen: panelOpen)
            DispatchQueue.main.async { deliver(frame) }
        }
        self.timer = timer
        timer.resume()
    }
}

@MainActor final class Monitor: ObservableObject {
    var history = History()

    func append(_ frame: Frame, visible: Bool) {
        // History and the menu item keep advancing during rewind. The held
        // panel only needs to render on a user action.
        if visible && !paused { objectWillChange.send() }
        history.append(frame)
    }
    func inspect(_ index: Int) {
        objectWillChange.send()
        history.inspect(index)
    }
    @Published var metric = Metric.cpu
    @Published var span = 60
    @Published var bars = UserDefaults.standard.bool(forKey:"stackedBars") {
        didSet { UserDefaults.standard.set(bars, forKey:"stackedBars") }
    }
    @Published var showDevices = false { didSet { refresh?() } }
    @Published var showInterfaces = false
    func value(_ frame: Frame?, _ metric: Metric) -> Double? {
        frame?.value(metric, devices:showDevices)
    }
    @Published var menuMetric = Metric(rawValue: UserDefaults.standard.string(forKey: "metric") ?? "") ?? .cpu {
        didSet {
            UserDefaults.standard.set(menuMetric.rawValue, forKey: "metric")
            refresh?()
        }
    }
    @Published var pinned = false { didSet { refresh?() } }
    @Published var message: String?
    var refresh: (() -> Void)?
    var close: (() -> Void)?
    private var icons: [Identity:NSImage] = [:]
    private var missingIcons: Set<Identity> = []
    func icon(_ id: Identity, name:String) -> NSImage? {
        if let image = icons[id] { return image }
        #if PREVIEW
        let paths = ["Safari":"/Applications/Safari.app","Music":"/System/Applications/Music.app",
                     "Finder":"/System/Library/CoreServices/Finder.app","Xcode":"/Applications/Xcode.app"]
        guard let path = paths[name], FileManager.default.fileExists(atPath:path) else { return nil }
        return NSWorkspace.shared.icon(forFile:path)
        #else
        if missingIcons.contains(id) { return nil }
        guard let app = NSRunningApplication(processIdentifier:id.pid),
              app.executableURL?.lastPathComponent == name,
              app.bundleURL?.pathExtension == "app", let image = app.icon else {
            if missingIcons.count > 512 { missingIcons.removeAll() }
            missingIcons.insert(id)
            return nil
        }
        if icons.count >= 32 { icons.removeAll(keepingCapacity: true) }
        icons[id] = image
        return image
        #endif
    }
    func releaseIcons() {
        icons.removeAll()
        missingIcons.removeAll()
    }
    var frame: Frame? { history.selected }
    var paused: Bool { history.frozen != nil }
    var shown: [Frame] {
        let all = history.frozen ?? history.frames
        guard let last = all.last else { return [] }
        return all.filter { last.date.timeIntervalSince($0.date) <= Double(span) + 0.25 }
    }
    func scrub(_ offset: Int) {
        let count = (history.frozen ?? history.frames).count
        inspect(count - shown.count + offset)
    }
    func resume() {
        guard paused else { return }
        objectWillChange.send()
        history.frozen = nil
    }
    func login() {
        do {
            let service = SMAppService.mainApp
            switch service.status {
            case .enabled: try service.unregister()
            case .requiresApproval: SMAppService.openSystemSettingsLoginItems()
            default:
                try service.register()
                if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            }
            objectWillChange.send()
        } catch { message = "Login item unavailable. Move Lilt to Applications and try again. \(error.localizedDescription)" }
    }
    func activityMonitor() {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.ActivityMonitor") else {
            message = "Couldn’t locate Activity Monitor."
            return
        }
        NSWorkspace.shared.openApplication(at: app, configuration: .init()) { _, error in
            if let error { DispatchQueue.main.async { self.message = error.localizedDescription } }
        }
    }
}

#if !PREVIEW
@main @MainActor final class App: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    static func main() {
        let app = NSApplication.shared
        let delegate = App()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
    let model = Monitor()
    let sampler = Sampler()
    let popover = NSPopover()
    var status: NSStatusItem!
    private var displayedMetric: Metric?
    private var displayedValue = ""
    func applicationDidFinishLaunching(_ notification: Notification) {
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = status.button {
            button.target = self
            button.action = #selector(toggle)
            button.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
            button.imagePosition = .imageLeading
        }
        popover.delegate = self
        popover.animates = true
        popover.appearance = NSAppearance(named: .darkAqua)

        model.close = { [weak self] in self?.popover.performClose(nil) }
        popover.behavior = .transient
        model.refresh = { [weak self] in
            guard let self else { return }
            popover.behavior = model.pinned ? .applicationDefined : .transient
            update()
        }
        update()
        sampler.start { [weak self] frame in
            guard let self else { return }
            model.append(frame, visible: popover.isShown)
            update()
        }
        if CommandLine.arguments.contains("--show") {
            DispatchQueue.main.asyncAfter(deadline: .now()+0.4) { self.toggle() }
        }
    }
    func update() {
        guard let b = status.button else { return }
        let m = model.menuMetric
        let f = model.history.frames.last
        let value = m.format(model.value(f,m))
        if m != displayedMetric {
            displayedMetric = m
            displayedValue = ""
            b.image = NSImage(systemSymbolName: m.icon, accessibilityDescription: m.rawValue)

        }
        let title = "Lilt · " + (m == .disk && model.showDevices ? "Device disk I/O" : m.title)
        if b.toolTip != title { b.toolTip = title }
        guard displayedValue != value else { return }
        displayedValue = value
        // The narrowest widths that show "100%" and "99%" next to either icon.
        // One digit keeps the two-digit width so that neighbors do not shift at 9-10%.
        let length: CGFloat = !m.percent ? 100 : value.count > 3 ? 52 : 45
        if status.length != length { status.length = length }
        b.title = value
        b.setAccessibilityLabel("Lilt \(m.rawValue) \(value)")
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !popover.isShown { toggle() }
        return true
    }
    @objc func toggle() {
        if popover.isShown { popover.performClose(nil); return }
        guard let button = status.button else { return }
        let controller = NSHostingController(rootView: Panel(model:model))
        let size = controller.view.fittingSize
        controller.view.setFrameSize(size)
        controller.preferredContentSize = size
        popover.contentViewController = controller
        popover.contentSize = size
        NSApp.activate(ignoringOtherApps: true)
        sampler.setPanelOpen(true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }
    func popoverDidClose(_ notification: Notification) {
        sampler.setPanelOpen(false)
        model.resume()
        model.pinned = false
        model.releaseIcons()
        popover.contentViewController = nil
    }
}
#endif
