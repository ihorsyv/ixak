import Foundation

/// One snapshot of the per-core tick counters. The kernel counters are
/// cumulative since boot, so a load figure only makes sense as the
/// difference between two snapshots (see `loadPercent(from:to:)`).
struct CPUTicks: Equatable {
    struct Core: Equatable {
        /// user + system + nice, wrapping like the kernel's 32-bit counters.
        var used: UInt32
        /// used + idle, wrapping.
        var total: UInt32
    }

    var cores: [Core]
}

/// Reads system-wide CPU load via the Mach host_processor_info API.
enum CPUMonitor {
    static func readTicks() -> CPUTicks? {
        var cpuInfo: processor_info_array_t?
        var numCpuInfo: mach_msg_type_number_t = 0
        var numCPUs: natural_t = 0

        let result = host_processor_info(
            mach_host_self(),
            PROCESSOR_CPU_LOAD_INFO,
            &numCPUs,
            &cpuInfo,
            &numCpuInfo
        )
        guard result == KERN_SUCCESS, let cpuInfo else { return nil }

        defer {
            let size = vm_size_t(numCpuInfo) * vm_size_t(MemoryLayout<integer_t>.stride)
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: cpuInfo), size)
        }

        var cores: [CPUTicks.Core] = []
        for i in 0..<Int(numCPUs) {
            let offset = Int(CPU_STATE_MAX) * i
            func counter(_ state: Int32) -> UInt32 {
                UInt32(bitPattern: cpuInfo[offset + Int(state)])
            }
            let used = counter(CPU_STATE_USER) &+ counter(CPU_STATE_SYSTEM) &+ counter(CPU_STATE_NICE)
            cores.append(.init(used: used, total: used &+ counter(CPU_STATE_IDLE)))
        }
        return CPUTicks(cores: cores)
    }

    /// Load over the interval between two snapshots, 0...100. Nil when no
    /// time passed or the core count changed. Per-core deltas use wrapping
    /// subtraction, so a counter that wrapped past UInt32.max still gives
    /// the right difference; sums are 64-bit so they can't overflow.
    static func loadPercent(from old: CPUTicks, to new: CPUTicks) -> Double? {
        guard old.cores.count == new.cores.count, !new.cores.isEmpty else { return nil }
        var used: UInt64 = 0
        var total: UInt64 = 0
        for (before, after) in zip(old.cores, new.cores) {
            used += UInt64(after.used &- before.used)
            total += UInt64(after.total &- before.total)
        }
        guard total > 0 else { return nil }
        return min(100, Double(used) / Double(total) * 100)
    }

    static var coreCount: Int {
        ProcessInfo.processInfo.activeProcessorCount
    }
}
