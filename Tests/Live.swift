import Foundation
@main struct Live {
    static func main() {
        let network = Traffic.snapshot()
        if network.isEmpty {
            precondition(ProcessInfo.processInfo.environment["LILT_REQUIRE_NETTOP"] != "1", "No nettop process summaries parsed")
            print("SKIP nettop unavailable or no active sockets")
        } else {
            print("PASS nettop process output parsed")
        }
        let a = Reading.collect()
        let start = Date()
        let beginCPU = clock()
        var x = 1
        repeat { for _ in 0..<10000 { x = x &* 31 &+ 1 } } while Date().timeIntervalSince(start) < 1
        let expected = 100 * Double(clock() - beginCPU) / Double(CLOCKS_PER_SEC) / Date().timeIntervalSince(start)
        let b = Reading.collect()
        let f = Frame(b, after: a)
        let me = f.leaders[.cpu]?.first { $0.id?.pid == getpid() }?.cpu ?? -1
        print("clock CPU", expected, "collector CPU", me, "checksum", x, "drives", f.devices.count)
        precondition(abs(me - expected) < 5 && me > 0 && f.values[.memory] != nil && f.values[.cpu] != nil && f.values[.disk] != nil && b.system.diskSize > 0)
        let timer = Date()
        var last = b
        for _ in 0..<20 {
            var next = Reading.collect()
            next.time = last.time + 2
            _ = Frame(next, after: last)
            last = next
        }
        print("ms/sample",Date().timeIntervalSince(timer)*50)
    }
}
