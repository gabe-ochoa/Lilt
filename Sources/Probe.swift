import Darwin
import Foundation
import IOKit
import IOKit.ps

// Reads Mach, process and I/O Registry counters. The @_cdecl names are the C
// symbols that the Blood app links, so keep them and the Probe.h layouts stable.

private func readBattery(into s: inout SystemStats) {
    s.battery = -1
    guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
          let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return }
    for source in list {
        guard let d = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
              d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else { continue }
        if let now = d[kIOPSCurrentCapacityKey] as? Int, let max = d[kIOPSMaxCapacityKey] as? Int,
           max > 0, now >= 0, now <= max {
            s.battery = Int32((100 * now + max / 2) / max)
        }
        s.charging = d[kIOPSIsChargingKey] as? Bool == true ? 1 : 0
        s.plugged = d[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue ? 1 : 0
        return
    }
}

@_cdecl("systemStats")
public func systemStats() -> SystemStats {
    var s = SystemStats()
    s.swap = .max
    let host = mach_host_self()
    defer { mach_port_deallocate(mach_task_self_, host) }

    var cpu = host_cpu_load_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: cpu) / MemoryLayout<integer_t>.size)
    let cpuResult = withUnsafeMutableBytes(of: &cpu) {
        host_statistics(host, HOST_CPU_LOAD_INFO, $0.baseAddress!.assumingMemoryBound(to: integer_t.self), &count)
    }
    if cpuResult == KERN_SUCCESS {
        // Tick order is CPU_STATE_USER, SYSTEM, IDLE, NICE.
        let (user, system, idle, nice) = cpu.cpu_ticks
        s.busy = UInt64(user) + UInt64(system) + UInt64(nice)
        s.kernel = UInt64(system)
        s.idle = UInt64(idle)
    }

    var vm = vm_statistics64_data_t()
    count = mach_msg_type_number_t(MemoryLayout.size(ofValue: vm) / MemoryLayout<integer_t>.size)
    let vmResult = withUnsafeMutableBytes(of: &vm) {
        host_statistics64(host, HOST_VM_INFO64, $0.baseAddress!.assumingMemoryBound(to: integer_t.self), &count)
    }
    if vmResult == KERN_SUCCESS {
        var length = MemoryLayout<UInt64>.size
        sysctlbyname("hw.memsize", &s.total, &length, nil, 0)
        let page = UInt64(vm_page_size)
        let wired = UInt64(vm.wire_count)
        let compressed = UInt64(vm.compressor_page_count)
        var anonymous = UInt64(vm.internal_page_count)
        if anonymous >= UInt64(vm.purgeable_count) { anonymous -= UInt64(vm.purgeable_count) }
        s.wired = wired * page
        s.compressed = compressed * page
        s.used = (anonymous + wired + compressed) * page
    }

    var swap = xsw_usage()
    var length = MemoryLayout<xsw_usage>.size
    if sysctlbyname("vm.swapusage", &swap, &length, nil, 0) == 0 { s.swap = swap.xsu_used }

    var fs = statfs()
    if statfs("/System/Volumes/Data", &fs) == 0 || statfs("/", &fs) == 0 {
        s.freeDisk = fs.f_bavail &* UInt64(fs.f_bsize)
        s.diskSize = fs.f_blocks &* UInt64(fs.f_bsize)
    }
    // The Blood app may call this without an enclosing autorelease pool.
    autoreleasepool { readBattery(into: &s) }
    return s
}

@_cdecl("secondsPerTick")
public func secondsPerTick() -> Double {
    var t = mach_timebase_info_data_t()
    mach_timebase_info(&t)
    return Double(t.numer) / Double(t.denom) / 1e9
}

@_cdecl("taskStats")
public func taskStats(_ rows: UnsafeMutablePointer<TaskStats>, _ capacity: Int32,
                      _ visible: UnsafeMutablePointer<Int32>) -> Int32 {
    let nameOffset = MemoryLayout<TaskStats>.offset(of: \.name)!
    let nameSize = MemoryLayout.size(ofValue: rows.pointee.name)
    return withUnsafeTemporaryAllocation(of: pid_t.self, capacity: 8192) { pids in
        let count = proc_listallpids(pids.baseAddress!, Int32(pids.count * MemoryLayout<pid_t>.size))
        visible.pointee = count
        var n = 0
        for i in 0..<min(max(0, Int(count)), pids.count) {
            if n >= Int(capacity) { break }
            let pid = pids[i]
            guard pid > 0 else { continue }
            var r = rusage_info_v4()
            let result = withUnsafeMutablePointer(to: &r) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                    proc_pid_rusage(pid, RUSAGE_INFO_V4, $0)
                }
            }
            guard result == 0 else { continue }
            let row = rows + n
            n += 1
            row.pointee.pid = pid
            row.pointee.birth = r.ri_proc_start_abstime
            row.pointee.cpu = r.ri_user_time &+ r.ri_system_time
            row.pointee.footprint = r.ri_phys_footprint
            row.pointee.readBytes = r.ri_diskio_bytesread
            row.pointee.writeBytes = r.ri_diskio_byteswritten
            let name = UnsafeMutableRawPointer(row) + nameOffset
            name.storeBytes(of: 0, as: UInt8.self)
            proc_name(pid, name, UInt32(nameSize))
        }
        return Int32(n)
    }
}

@_cdecl("linkStats")
public func linkStats(_ rows: UnsafeMutablePointer<LinkStats>, _ capacity: Int32) -> Int32 {
    var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
    var size = 0
    guard sysctl(&mib, 6, nil, &size, nil, 0) == 0, size > 0 else { return -1 }
    let buffer = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 16)
    defer { buffer.deallocate() }
    guard sysctl(&mib, 6, buffer, &size, nil, 0) == 0 else { return -1 }

    let nameOffset = MemoryLayout<LinkStats>.offset(of: \.name)!
    let nameSize = MemoryLayout.size(ofValue: rows.pointee.name)
    var name = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
    var n = 0
    var offset = 0
    while offset + MemoryLayout<if_msghdr>.size <= size, n < Int(capacity) {
        // Messages are packed, so a header can start at an unaligned address.
        let start = buffer + offset
        let header = start.loadUnaligned(as: if_msghdr.self)
        let length = Int(header.ifm_msglen)
        guard length > 0, offset + length <= size else { break }
        offset += length
        guard Int32(header.ifm_type) == RTM_IFINFO2, length >= MemoryLayout<if_msghdr2>.size else { continue }
        let message = start.loadUnaligned(as: if_msghdr2.self)
        guard Int32(message.ifm_data.ifi_type) == IFT_ETHER, message.ifm_flags & IFF_UP != 0,
              if_indextoname(UInt32(message.ifm_index), &name) != nil,
              strncmp(name, "en", 2) == 0 else { continue }
        let row = rows + n
        n += 1
        strlcpy((UnsafeMutableRawPointer(row) + nameOffset).assumingMemoryBound(to: CChar.self), name, nameSize)
        row.pointee.incoming = message.ifm_data.ifi_ibytes
        row.pointee.outgoing = message.ifm_data.ifi_obytes
    }
    return Int32(n)
}

private func property(_ entry: io_registry_entry_t, _ key: String) -> CFTypeRef? {
    IORegistryEntryCreateCFProperty(entry, key as CFString, nil, 0)?.takeRetainedValue()
}

private func deviceRow(_ driver: io_registry_entry_t) -> DeviceStats? {
    guard let stats = property(driver, "Statistics") as? NSDictionary,
          let read = stats["Bytes (Read)"] as? NSNumber,
          let written = stats["Bytes (Write)"] as? NSNumber else { return nil }
    var row = DeviceStats()
    row.readBytes = read.uint64Value
    row.writeBytes = written.uint64Value

    var media: io_iterator_t = 0
    guard IORegistryEntryGetChildIterator(driver, kIOServicePlane, &media) == KERN_SUCCESS else { return nil }
    defer { IOObjectRelease(media) }
    while case let child = IOIteratorNext(media), child != 0 {
        defer { IOObjectRelease(child) }
        guard let name = property(child, "BSD Name") as? String,
              IORegistryEntryGetRegistryEntryID(child, &row.registryID) == KERN_SUCCESS else { continue }
        let copied = withUnsafeMutableBytes(of: &row.name) {
            name.utf8.count < $0.count
                && strlcpy($0.baseAddress!.assumingMemoryBound(to: CChar.self), name, $0.count) < $0.count
        }
        guard copied else { continue }
        row.size = (property(child, "Size") as? NSNumber)?.uint64Value ?? 0
        return row
    }
    return nil
}

// Match the driver once per disk, not each APFS volume or partition.
@_cdecl("deviceStats")
public func deviceStats(_ rows: UnsafeMutablePointer<DeviceStats>, _ capacity: Int32) -> Int32 {
    var drivers: io_iterator_t = 0
    guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOBlockStorageDriver"),
                                       &drivers) == KERN_SUCCESS else { return -1 }
    defer { IOObjectRelease(drivers) }
    var count = 0
    while count < Int(capacity), case let driver = IOIteratorNext(drivers), driver != 0 {
        defer { IOObjectRelease(driver) }
        autoreleasepool {
            guard let row = deviceRow(driver) else { return }
            rows[count] = row
            count += 1
        }
    }
    return Int32(count)
}
