import Foundation

enum Metric: String, CaseIterable {
    case cpu = "CPU", memory = "Memory", disk = "Disk", network = "Network"
    var percent: Bool { self == .cpu || self == .memory }
    func format(_ v: Double?) -> String {
        guard let v else { return "–" }
        return percent ? "\(Int(v.rounded()))%" : bytes(v) + "/s"
    }
}

func bytes(_ n: Double, binary: Bool = false) -> String {
    let base = binary ? 1024.0 : 1000.0
    let units = binary ? ["B","KiB","MiB","GiB","TiB"] : ["B","KB","MB","GB","TB"]
    var value = n, index = 0
    while value.rounded() >= base && index < units.count - 1 { value /= base; index += 1 }
    return String(format: (value*10).rounded() < 100 && index > 0 ? "%.1f " : "%.0f ", value) + units[index]
}

struct Counts {
    var first: UInt64
    var second: UInt64
    func delta(_ old: Counts?) -> (Double, Double)? {
        guard let old, first >= old.first, second >= old.second else { return nil }
        return (Double(first - old.first), Double(second - old.second))
    }
}

struct Identity: Hashable {
    let pid: Int32
    let birth: UInt64
}

struct TaskReading {
    let name: String
    let cpu: UInt64
    let memory: UInt64
    let disk: Counts
}

struct Reading {
    var time: TimeInterval
    var system: SystemStats
    var tasks: [Identity: TaskReading] = [:]
    var links: [String: Counts] = [:]
    var devices: [UInt64: Device] = [:]
    var traffic: [Int32: Counts] = [:]
    var trafficTime: Double?
    var visible = 0
    var thermal = ProcessInfo.processInfo.thermalState

    static func collect() -> Reading {
        var reading = Reading(time: ProcessInfo.processInfo.systemUptime, system: systemStats())
        var visible: Int32 = 0
        let buffer = UnsafeMutablePointer<TaskStats>.allocate(capacity: 8192)
        defer { buffer.deallocate() }
        let count = taskStats(buffer, 8192, &visible)
        reading.visible = Int(visible)
        for i in 0..<Int(count) {
            var t = buffer[i]
            let name = withUnsafeBytes(of: &t.name) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            reading.tasks[Identity(pid: t.pid, birth: t.birth)] = TaskReading(
                name: name.isEmpty ? "Process \(t.pid)" : name, cpu: t.cpu, memory: t.footprint,
                disk: Counts(first: t.readBytes, second: t.writeBytes))
        }
        var links = [LinkStats](repeating: LinkStats(), count: 64)
        let n = linkStats(&links, 64)
        for var link in links.prefix(max(0, Int(n))) {
            let name = withUnsafeBytes(of: &link.name) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            reading.links[name] = Counts(first: link.incoming, second: link.outgoing)
        }
        reading.devices = Device.collect()
        return reading
    }
}

struct Row {
    let name: String
    let id: Identity?
    let cpu: Double?
    let memory: Double
    let rates: (Double, Double)?
    var total: Double? { rates.map { $0.0 + $0.1 } }
    func score(_ metric: Metric) -> Double? {
        switch metric {
        case .cpu: cpu
        case .memory: memory
        default: total
        }
    }
}

struct Frame {
    let date: Date
    let system: SystemStats
    let thermal: ProcessInfo.ThermalState
    let coverage: String
    var values: [Metric: Double] = [:]
    var pairs: [Metric: (Double, Double)] = [:]
    var leaders: [Metric: [Row]] = [:]

    var devices: [Row] = []
    var networkTasks: [Row] = []
    var taskTraffic: Double?
    var kernelShare: Double?
    var devicePair: (Double, Double)?
    var deviceTotal: Double? { devicePair.map { $0.0 + $0.1 } }

    func value(_ metric: Metric, devices: Bool) -> Double? {
        metric == .disk && devices ? deviceTotal : values[metric]
    }

    // Each layer uses the same axis units as the aggregate reading.
    func layers(_ metric: Metric, devices: Bool) -> [Double] {
        guard let total = value(metric, devices: devices) else { return [] }
        switch metric {
        case .cpu:
            guard let kernelShare else { return [] }
            return [total - kernelShare, kernelShare]
        case .memory:
            guard system.used > 0 else { return [0,0,0] }
            let scale = total / Double(system.used)
            let wired = Double(system.wired) * scale
            let compressed = Double(system.compressed) * scale
            return [max(0, total - wired - compressed), wired, compressed]
        default:
            guard let pair = (metric == .disk && devices ? devicePair : pairs[metric]) else { return [] }
            return [pair.0, pair.1]
        }
    }

    init(_ now: Reading, after previous: Reading?, date: Date = Date(),
         tick: Double = secondsPerTick()) {
        self.date = date
        system = now.system
        thermal = now.thermal
        coverage = now.visible <= 0 ? "Process list unavailable" : "\(now.tasks.count) of \(now.visible) processes visible"
        let dt = now.time - (previous?.time ?? now.time)
        let old = Cadence.validInterval.contains(dt) ? previous : nil
        if system.total > 0 {
            values[.memory] = min(100, 100 * Double(system.used) / Double(system.total))
        }
        let cpu = Counts(first: system.busy, second: system.idle)
        if let old, old.system.busy + old.system.idle > 0,
           let (busy,idle) = cpu.delta(Counts(first: old.system.busy, second: old.system.idle)),
           busy + idle > 0 {
            values[.cpu] = 100 * busy / (busy + idle)
            if system.kernel >= old.system.kernel {
                kernelShare = 100 * min(busy, Double(system.kernel - old.system.kernel)) / (busy + idle)
            }
        }
        let tasks = now.tasks.map { key, t in
            let prior = old?.tasks[key]
            let load = prior.flatMap { p in
                t.cpu >= p.cpu ? Double(t.cpu - p.cpu) * tick * 100 / dt : nil
            }
            return Row(name: t.name, id: key, cpu: load, memory: Double(t.memory),
                       rates: t.disk.delta(prior?.disk).map { ($0 / dt, $1 / dt) })
        }
        let links = now.links.map { name, link in
            Row(name: name, id: nil, cpu: nil, memory: 0,
                rates: link.delta(old?.links[name]).map { ($0 / dt, $1 / dt) })
        }
        let drives = now.devices.map { key, device in
            Row(name: device.label, id: nil, cpu: nil, memory: 0,
                rates: device.counts.delta(old?.devices[key]?.counts).map { ($0 / dt, $1 / dt) })
        }
        let trafficDT = (now.trafficTime ?? now.time) - (old?.trafficTime ?? old?.time ?? now.time)
        let processes = now.tasks.compactMap { key, task -> Row? in
            guard Cadence.validInterval.contains(trafficDT), old?.tasks[key] != nil, let counters = now.traffic[key.pid],
                  let (down, up) = counters.delta(old?.traffic[key.pid]) else { return nil }
            return Row(name: task.name, id: key, cpu: nil, memory: 0, rates: (down / trafficDT, up / trafficDT))
        }
        if let pair = Self.sum(processes) { taskTraffic = pair.0 + pair.1 }
        networkTasks = Self.rank(processes.filter { ($0.total ?? 0) > 0 }, by: .network)
        devices = Self.rank(drives, by: .disk)
        devicePair = Self.sum(drives)
        for metric in Metric.allCases {
            let rows = metric == .network ? links : tasks
            if !metric.percent, let pair = Self.sum(rows) {
                values[metric] = pair.0 + pair.1
                pairs[metric] = pair
            }
            leaders[metric] = Self.rank(metric == .disk ? rows.filter { ($0.total ?? 0) > 0 } : rows, by: metric)
        }
    }

    private static func sum(_ rows: [Row]) -> (Double,Double)? {
        let pairs = rows.compactMap(\.rates)
        guard !pairs.isEmpty else { return nil }
        return pairs.reduce((0,0)) { ($0.0 + $1.0, $0.1 + $1.1) }
    }

    private static func rank(_ rows: [Row], by metric: Metric) -> [Row] {
        let valid = rows.filter { $0.score(metric) != nil }
        return Array(valid.sorted {
            let x = $0.score(metric) ?? 0, y = $1.score(metric) ?? 0
            if x != y { return x > y }
            if $0.name != $1.name { return $0.name < $1.name }
            return ($0.id?.pid ?? 0) < ($1.id?.pid ?? 0)
        }.prefix(20))
    }
}

struct History {
    private(set) var frames: [Frame] = []
    var frozen: [Frame]?
    var index = 0
    var selected: Frame? { if let frozen { frozen[index] } else { frames.last } }
    mutating func append(_ frame: Frame) {
        if let last = frames.last, !(0..<Cadence.gapLimit).contains(frame.date.timeIntervalSince(last.date)) {
            frames.removeAll()
        }
        frames.append(frame)
        frames.removeAll { frame.date.timeIntervalSince($0.date) > 300 }
        if frames.count > 160 { frames.removeFirst() }
    }
    mutating func inspect(_ i: Int) {
        if frozen == nil { frozen = frames }
        index = min(max(0,i), max(0,(frozen?.count ?? 1)-1))
        if frozen?.isEmpty == true { frozen = nil }
    }
}

extension Row {
    var key: String {
        guard let id else { return name }
        return "\(id.pid)-\(id.birth)"
    }
}

func cores(_ percent: Double?) -> String {
    guard let percent else { return "–" }
    if percent > 0 && percent < 1 { return "<0.01" }
    return String(format:"%.2f",percent/100)
}

// Keep a three-second warm-up pair. Skip alternate ticks in the background.
struct Cadence {
    static let tick = 3
    static let gapLimit = Double(tick * 5)
    static let validInterval = 0.1..<gapLimit
    private var skipNext = false
    private var first = true
    mutating func shouldCollect(panelOpen: Bool) -> Bool {
        if first { first = false; return true }
        let collect = panelOpen || !skipNext
        skipNext = !panelOpen && collect
        return collect
    }
}

struct Timeline {
    let positions: [Double]

    init(_ dates: [Date]) {
        guard let first = dates.first, let last = dates.last, last > first else {
            positions = Array(repeating: 1, count: dates.count)
            return
        }
        let duration = last.timeIntervalSince(first)
        positions = dates.map { $0.timeIntervalSince(first) / duration }
    }

    func selection(x: Double, width: Double, peak: Int?) -> Int {
        guard width > 0, !positions.isEmpty else { return 0 }
        if let peak, positions.indices.contains(peak) {
            let snap = min(6, spacing(at: peak) * width * 0.9)
            if abs(x - positions[peak]*width) <= snap { return peak }
        }
        return positions.indices.min { abs(positions[$0]*width-x) < abs(positions[$1]*width-x) } ?? 0
    }

    func spacing(at i: Int) -> Double {
        let left = i > 0 ? positions[i] - positions[i-1] : 1
        let right = i+1 < positions.count ? positions[i+1] - positions[i] : 1
        return min(left,right)
    }
}
