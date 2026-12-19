import Foundation

@main struct Tests {
    static func main() {
        var s = SystemStats()
        s.total = 100
        s.used = 75
        s.busy = 100
        s.idle = 50
        let id = Identity(pid: 7, birth: 1)
        let initial = Counts(first: 100, second: 5)
        let start = TaskReading(name:"worker",cpu:10,memory:100,disk:initial)
        var a = Reading(time:10,system:s,tasks:[id:start],links:["en0":initial])
        let first = Frame(a,after:nil)
        precondition(first.values == [.memory:75])
        s.wired = 20
        s.compressed = 10
        s.kernel = 2
        s.busy += 5
        s.idle += 15
        let end = TaskReading(name:"worker",cpu:110,memory:200,disk:Counts(first:1100,second:5))
        var b = Reading(time:12,system:s,tasks:[id:end],links:["en0":Counts(first:100,second:25)])
        let result = Frame(b,after:a,tick:0.01)
        precondition(result.values == [.memory:75,.cpu:25,.disk:500,.network:10])
        precondition(result.leaders[.cpu]?.first?.cpu == 50)
        precondition(result.pairs[.network]?.1 == 10 && result.pairs[.disk]?.0 == 500)
        a.traffic = Traffic.parse("time,,bytes_in,bytes_out,\n09:00:00,example.7,100,500,\n")
        b.traffic = Traffic.parse("09:00:02,Worker, beta.7,800,600,\nbad.data,foo,bar,\n")
        a.devices[5] = Device(label:"disk0", counts:initial)
        b.devices[5] = Device(label:"disk0", counts:Counts(first:300,second:205))
        b.devices[6] = Device(label:"disk1", counts:initial)
        let io = Frame(b,after:a)
        precondition(io.networkTasks.first?.rates?.0 == 350 && io.networkTasks.first?.rates?.1 == 50)
        precondition(io.devices.count == 1 && io.deviceTotal == 200 && io.values[.disk] == 500)
        precondition(io.values[.network] == 10 && io.networkTasks.first?.id == id)
        precondition(Frame(b,after:nil).networkTasks.isEmpty)
        precondition(io.layers(.cpu,devices:false) == [15,10])
        precondition(io.layers(.memory,devices:false) == [45,20,10])
        for metric in Metric.allCases {
            for devices in [true,false] {
                let sum = io.layers(metric,devices:devices).reduce(0,+)
                precondition(sum == io.value(metric,devices:devices))
            }
        }
        var delayed = b
        delayed.trafficTime = 14
        precondition(Frame(delayed,after:a).taskTraffic == 200)
        delayed.traffic = [:]
        precondition(Frame(delayed,after:a).taskTraffic == nil)
        delayed.traffic = a.traffic
        precondition(Frame(delayed,after:a).networkTasks.isEmpty)
        precondition(bytes(999_600) == "1.0 MB" && bytes(9960) == "10 KB")
        var reset = b
        reset.traffic[7] = Counts(first:0,second:0)
        reset.devices[5] = Device(label:"disk0",counts:Counts(first:0,second:0))
        precondition(Frame(reset,after:a).networkTasks.isEmpty && Frame(reset,after:a).deviceTotal == nil)
        var late = b
        late.time = 19
        let afterDelay = Frame(late, after:a)
        precondition(afterDelay.values[.cpu] == 25 && afterDelay.taskTraffic != nil)
        var delayedHistory = History()
        delayedHistory.append(Frame(a, after:nil, date:Date(timeIntervalSince1970:10)))
        delayedHistory.append(Frame(late, after:a, date:Date(timeIntervalSince1970:19)))
        precondition(delayedHistory.frames.count == 2)
        delayedHistory.append(Frame(late, after:nil, date:Date(timeIntervalSince1970:34)))
        precondition(delayedHistory.frames.count == 1)
        b.tasks = [Identity(pid:7,birth:2):end]
        b.links["en0"] = Counts(first:0,second:10)
        let reuse = Frame(b,after:a)
        precondition(reuse.networkTasks.isEmpty)
        precondition(reuse.leaders[.cpu]?.isEmpty == true && reuse.values[.disk] == nil && reuse.values[.network] == nil)
        b.time = 25
        precondition(Frame(b,after:a).values == [.memory:75])
        var c = b
        c.time += 2
        precondition(Frame(c,after:b).values[.disk] == 0)
        var history = History()
        history.inspect(7)
        precondition(history.selected == nil)
        for i in 0...250 {
            history.append(Frame(a,after:nil,date:Date(timeIntervalSince1970:Double(i*2))))
            if i == 5 { history.inspect(1) }
        }
        precondition(history.frames.count == 151 && history.selected?.date.timeIntervalSince1970 == 2)
        history.frozen = nil
        precondition(history.selected?.date.timeIntervalSince1970 == 500)
        history.append(Frame(a,after:nil,date:Date(timeIntervalSince1970:499)))
        precondition(history.frames.count == 1)
        history.append(first)
        precondition(history.frames.count == 1)
        var cadence = Cadence()
        var reading = late
        reading.thermal = .nominal
        let quiet = Frame(reading, after: a)
        precondition(cadence.delay(after: first, panelOpen: false) == 3)
        precondition(cadence.delay(after: quiet, panelOpen: false) == 6)
        precondition(cadence.delay(after: quiet, panelOpen: false) == 9)
        precondition(cadence.delay(after: quiet, panelOpen: true) == 3)
        for metric in [Metric.cpu, .network, .disk] {
            var busy = quiet
            busy.values[metric] = 7_000_000
            precondition(cadence.delay(after: quiet, panelOpen: false) == 6)
            precondition(cadence.delay(after: quiet, panelOpen: false) == 9)
            precondition(cadence.delay(after: busy, panelOpen: false) == 6)
        }
        reading.thermal = .serious
        let warm = Frame(reading, after: a)
        precondition(cadence.delay(after: warm, panelOpen: false) == 6)
        precondition(cadence.delay(after: warm, panelOpen: false) == 6)

        // Compare the bounded selection against a full sort with frequent ties.
        var many = a
        many.tasks.removeAll()
        for pid in 1...500 {
            many.tasks[Identity(pid: Int32(pid), birth: 1)] = TaskReading(
                name: "app-\(pid % 5)", cpu: 1, memory: UInt64(pid % 7), disk: initial)
        }
        let expected = many.tasks.keys.sorted { left, right in
            if left.pid % 7 != right.pid % 7 { return left.pid % 7 > right.pid % 7 }
            if left.pid % 5 != right.pid % 5 { return left.pid % 5 < right.pid % 5 }
            return left.pid < right.pid
        }
        let ranked = Frame(many, after: nil).leaders[.memory] ?? []
        precondition(ranked.compactMap(\.id) == Array(expected.prefix(20)))
        for times in [Array(stride(from: 0, through: 60, by: 6)),
                      Array(stride(from: 0, through: 300, by: 3)),
                      [0,9,18,27,33,39,45,48,51,54,57,60], [0], [0,3], [0,3,3,6]] {
            let layout = Timeline(times.map { Date(timeIntervalSince1970: Double($0)) }, bars: true)
            for width in [72.0, 307.0, 342.0] {
                var lastEnd = 0.0
                for i in times.indices {
                    let bar = layout.bar(at: i, width: width, small: width == 72)
                    precondition(bar.width > 0 && bar.x >= lastEnd && bar.x + bar.width <= width)
                    if i > 0 { precondition(bar.x - lastEnd <= (width == 72 ? 0.501 : 1.501)) }
                    for x in [bar.x, bar.x + bar.width / 2, bar.x + bar.width] {
                        precondition(layout.selection(x: x, width: width, peak: 1) == i)
                    }
                    lastEnd = bar.x + bar.width
                }
                precondition(width - lastEnd < 1)
            }
        }
        let mixed = Timeline([0,6,12,15,18].map { Date(timeIntervalSince1970:Double($0)) })
        precondition(mixed.selection(x:60,width:180,peak:nil) == 1)
        precondition(mixed.selection(x:149,width:180,peak:2) == 3)
        let timeline = Timeline((0...5).map { Date(timeIntervalSince1970:Double($0)) })
        precondition(timeline.selection(x:35,width:100,peak:2) == 2)
        precondition(timeline.selection(x:29,width:100,peak:2) == 1)
        precondition(timeline.selection(x:-4,width:100,peak:2) == 0)
        precondition(timeline.selection(x:120,width:100,peak:2) == 5)
        precondition(Timeline([]).selection(x:1,width:0,peak:nil) == 0)
        precondition(cores(144) == "1.44" && cores(0.4) == "<0.01")
        print("PASS warm-up, usage, units, PID reuse, reset, recovery, history and inspection")
    }
}
