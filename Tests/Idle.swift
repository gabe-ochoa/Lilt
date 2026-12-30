import Foundation

@main struct Idle {
    static func findLilt() -> TaskStats {
        let tasks = UnsafeMutablePointer<TaskStats>.allocate(capacity: 8192)
        defer { tasks.deallocate() }
        var visible: Int32 = 0
        for i in 0..<Int(taskStats(tasks, 8192, &visible)) {
            var task = tasks[i]
            let name = withUnsafeBytes(of: &task.name) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            if name == "Lilt" { return task }
        }
        FileHandle.standardError.write(Data("Launch Lilt first.\n".utf8))
        exit(1)
    }

    static func childTicks(_ pid: Int32) -> UInt64 {
        var sample = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &sample) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        guard result == 0 else { exit(1) }
        return sample.ri_child_user_time + sample.ri_child_system_time
    }

    static func main() {
        let a = findLilt()
        let children = childTicks(a.pid)
        let start = mach_absolute_time()
        sleep(90)
        let b = findLilt()
        guard a.birth == b.birth, a.pid == b.pid, b.cpu >= a.cpu else { exit(1) }
        let usage = 100 * Double(b.cpu - a.cpu) / Double(mach_absolute_time() - start)
        print(String(format: "90-second CPU %.3f%% of one core, footprint %.1f MiB", usage, Double(b.footprint) / 1048576))
        let helpers = 100 * Double(childTicks(b.pid) - children) / Double(mach_absolute_time() - start)
        print(String(format: "Exited children %.3f%%, combined %.3f%% of one core", helpers, usage + helpers))
        exit(usage + helpers > 1 ? 1 : 0)
    }
}
