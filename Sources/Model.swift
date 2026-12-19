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
        reading.tasks.reserveCapacity(Int(count))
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
        let processes = tasks.compactMap { task -> Row? in
            guard Cadence.validInterval.contains(trafficDT), let key = task.id,
                  let counters = now.traffic[key.pid], old?.tasks[key] != nil,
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
        var first = 0.0, second = 0.0, measured = false
        for row in rows {
            guard let rates = row.rates else { continue }
            measured = true
            first += rates.0
            second += rates.1
        }
        return measured ? (first, second) : nil
    }

    // Keep only the rows we can display, with stable ordering for ties.
    private static func rank(_ rows: [Row], by metric: Metric) -> [Row] {
        var top: [Row] = []
        top.reserveCapacity(min(20, rows.count))
        for row in rows {
            guard let score = row.score(metric) else { continue }
            func precedes(_ other: Row) -> Bool {
                let value = other.score(metric) ?? 0
                if score != value { return score > value }
                if row.name != other.name { return row.name < other.name }
                return (row.id?.pid ?? 0) < (other.id?.pid ?? 0)
            }
            if top.count == 20 {
                guard precedes(top[19]) else { continue }
                top.removeLast()
            }
            var i = top.count
            while i > 0 && precedes(top[i-1]) { i -= 1 }
            top.insert(row, at: i)
        }
        return top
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

// Keep a fast baseline pair and recover promptly from missing readings.
// Only stretch the interval after two quiet samples with the panel closed.
struct Cadence {
    static let tick = 3
    static let gapLimit = 15.0
    static let validInterval = 0.1..<gapLimit
    private var wasQuiet = false

    mutating func delay(after frame: Frame, panelOpen: Bool) -> Int {
        guard !panelOpen, let cpu = frame.values[.cpu] else {
            wasQuiet = false
            return Self.tick
        }
        let quiet = cpu < 30 && frame.thermal == .nominal
            && (frame.values[.network] ?? 0) < 1_000_000
            && max(frame.deviceTotal ?? 0, frame.values[.disk] ?? 0) < 5_000_000
        defer { wasQuiet = quiet }
        return quiet && wasQuiet ? 9 : 6
    }
}

struct Timeline {
    let positions: [Double]
    // Each bar covers its sample interval. Early readings grow from the right
    // so the very first observation doesn't fill the entire chart.
    let barEdges: [Double]

    init(_ dates: [Date], bars: Bool = false) {
        if bars, !dates.isEmpty {
            let intervals = zip(dates, dates.dropFirst()).map { max(0.1, $1.timeIntervalSince($0)) }
            let first = intervals.first ?? Double(Cadence.tick)
            let duration = first + intervals.reduce(0, +)
            let span = max(duration, min(first, 6) * 8)
            var edges = Array(repeating: 1.0, count: dates.count + 1)
            for i in dates.indices.reversed() {
                let seconds = i == 0 ? first : intervals[i - 1]
                edges[i] = max(0, edges[i+1] - seconds / span)
            }
            barEdges = edges
            positions = zip(edges, edges.dropFirst()).map { ($0 + $1) / 2 }
            return
        }
        barEdges = []
        guard let first = dates.first, let last = dates.last, last > first else {
            positions = Array(repeating: 1, count: dates.count)
            return
        }
        let duration = last.timeIntervalSince(first)
        positions = dates.map { $0.timeIntervalSince(first) / duration }
    }

    func selection(x: Double, width: Double, peak: Int?) -> Int {
        guard width > 0, !positions.isEmpty else { return 0 }
        if !barEdges.isEmpty {
            // Hit testing uses the drawn edges even at a cadence transition.
            return barEdges.dropFirst().firstIndex { $0 * width > x }.map { $0 - 1 } ?? positions.count - 1
        }
        if let peak, positions.indices.contains(peak) {
            let snap = min(6, spacing(at: peak) * width * 0.9)
            if abs(x - positions[peak]*width) <= snap { return peak }
        }
        return positions.indices.min { abs(positions[$0]*width-x) < abs(positions[$1]*width-x) } ?? 0
    }

    func bar(at i: Int, width: Double, small: Bool) -> (x: Double, width: Double) {
        let start = barEdges[i] * width
        let slot = (barEdges[i+1] - barEdges[i]) * width
        let gap = min(small ? 0.5 : 1.5, slot * 0.16)
        return (start + gap / 2, slot - gap)
    }

    func spacing(at i: Int) -> Double {
        let left = i > 0 ? positions[i] - positions[i-1] : 1
        let right = i+1 < positions.count ? positions[i+1] - positions[i] : 1
        return min(left,right)
    }
}
