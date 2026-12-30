import Darwin

// Small Darwin helpers for the Blood app. The @_cdecl names match
// blood/core/src/probe.blood.

@_cdecl("lilt_uptime_s")
public func liltUptime() -> Double {
    Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1e9
}

@_cdecl("lilt_wall_s")
public func liltWall() -> Double {
    var ts = timespec()
    clock_gettime(CLOCK_REALTIME, &ts)
    return Double(ts.tv_sec) + Double(ts.tv_nsec) / 1e9
}

private func sysctlInt(_ name: String) -> Int32? {
    var value: Int32 = 0
    var length = MemoryLayout<Int32>.size
    return sysctlbyname(name, &value, &length, nil, 0) == 0 ? value : nil
}

// Maps the Darwin thermal level to 0=nominal, 1=fair, 2=serious, 3=critical.
@_cdecl("lilt_thermal_state")
public func liltThermalState() -> Int32 {
    guard let level = sysctlInt("machdep.xcpm.cpu_thermal_level"), level > 0 else { return 0 }
    return level < 50 ? 1 : level < 80 ? 2 : 3
}

@_cdecl("lilt_processor_count")
public func liltProcessorCount() -> Int32 {
    max(1, sysctlInt("hw.logicalcpu") ?? 1)
}

@_cdecl("lilt_self_phys_footprint")
public func liltSelfPhysFootprint() -> UInt64 {
    var r = rusage_info_v4()
    let result = withUnsafeMutablePointer(to: &r) {
        $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
            proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0)
        }
    }
    return result == 0 ? r.ri_phys_footprint : 0
}

@_cdecl("lilt_self_pid")
public func liltSelfPid() -> Int32 { getpid() }
