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
        let ticks = [false,false,false,false,false,true,true,false,false]
        precondition(ticks.map { cadence.shouldCollect(panelOpen:$0) } == [true,true,false,true,false,true,true,true,false])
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
