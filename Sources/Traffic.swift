import Foundation

enum Traffic {
    // -P selects process summaries only. No connection rows, DNS lookups or shell.
    static func snapshot() -> [Int32: Counts] {
        let tool = Process()
        let output = Pipe()
        tool.executableURL = URL(fileURLWithPath: "/usr/bin/nettop")
        tool.arguments = ["-P", "-n", "-x", "-L", "1", "-t", "external", "-J", "bytes_in,bytes_out"]
        tool.environment = ["LC_ALL": "C"]
        tool.standardInput = FileHandle.nullDevice
        tool.standardOutput = output
        tool.standardError = FileHandle.nullDevice
        do {
            try tool.run()
            let deadline = DispatchWorkItem {
                if tool.isRunning { tool.terminate() }
            }
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1.5, execute: deadline)
            defer { deadline.cancel() }
            let data = try output.fileHandleForReading.readToEnd()
            tool.waitUntilExit()
            guard tool.terminationStatus == 0, let data else { return [:] }
            return parse(String(decoding: data, as: UTF8.self))
        } catch {
            if tool.isRunning { tool.terminate() }
            return [:]
        }
    }

    // nettop CSV can contain a timestamp, dots and commas in the process
    // name, and a trailing comma. Read the PID and byte columns from the end.
    static func parse(_ csv: String) -> [Int32: Counts] {
        var result: [Int32: Counts] = [:]
        for line in csv.split(whereSeparator: \.isNewline) {
            var fields = line.split(separator: ",", omittingEmptySubsequences: false)
            while fields.last?.isEmpty == true { fields.removeLast() }
            guard fields.count >= 3,
                  let sent = UInt64(fields.removeLast().trimmingCharacters(in: .whitespaces)),
                  let received = UInt64(fields.removeLast().trimmingCharacters(in: .whitespaces)),
                  let process = fields.last, let dot = process.lastIndex(of: "."),
                  let pid = Int32(process[process.index(after: dot)...].trimmingCharacters(in: CharacterSet(charactersIn: " \""))),
                  pid > 0 else { continue }
            result[pid] = Counts(first: received, second: sent)
        }
        return result
    }
}

struct Device {
    let label: String
    let counts: Counts

    static func collect() -> [UInt64: Device] {
        var results: [UInt64: Device] = [:]
        var disks = [DeviceStats](repeating: DeviceStats(), count: 64)
        let count = deviceStats(&disks, 64)
        for var d in disks.prefix(max(0, Int(count))) {
            let name = withUnsafeBytes(of: &d.name) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            let label = d.size > 0 ? name + " · " + bytes(Double(d.size)) : name
            results[d.registryID] = Device(label: label, counts: Counts(first:d.readBytes, second:d.writeBytes))
        }
        return results
    }
}
