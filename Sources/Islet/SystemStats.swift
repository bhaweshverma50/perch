import Foundation
import AppKit
import Combine
import IOKit.ps

/// Lightweight system glance sampling: battery (IOKit power sources), CPU (host load
/// deltas), RAM (vm statistics). Sampled on a timer only while the island is expanded.
@MainActor
final class SystemStats: ObservableObject {
    @Published private(set) var batteryPercent: Int?
    @Published private(set) var isCharging = false
    @Published private(set) var cpuUsage: Double = 0     // 0…1
    @Published private(set) var ramUsage: Double = 0     // 0…1
    @Published private(set) var ramUsedGB: Double = 0

    private var timer: AnyCancellable?
    private var lastCPUTicks: (user: UInt64, system: UInt64, idle: UInt64, nice: UInt64)?

    func startSampling(interval: TimeInterval = 2.0) {
        sample()
        timer = Timer.publish(every: interval, on: .main, in: .common).autoconnect()
            .sink { [weak self] _ in self?.sample() }
    }

    func stopSampling() { timer = nil }

    func sample() {
        sampleBattery()
        sampleCPU()
        sampleRAM()
    }

    private func sampleBattery() {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef] else {
            batteryPercent = nil
            return
        }
        for source in sources {
            guard let info = IOPSGetPowerSourceDescription(snapshot, source)?
                    .takeUnretainedValue() as? [String: Any],
                  let capacity = info[kIOPSCurrentCapacityKey] as? Int,
                  let max = info[kIOPSMaxCapacityKey] as? Int, max > 0 else { continue }
            batteryPercent = Int((Double(capacity) / Double(max) * 100).rounded())
            isCharging = (info[kIOPSIsChargingKey] as? Bool) ?? false
            return
        }
        batteryPercent = nil   // desktop Macs: hide the battery cell
    }

    private func sampleCPU() {
        var size = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size)
        var load = host_cpu_load_info_data_t()
        let result = withUnsafeMutablePointer(to: &load) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(size)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &size)
            }
        }
        guard result == KERN_SUCCESS else { return }
        let ticks = (user: UInt64(load.cpu_ticks.0), system: UInt64(load.cpu_ticks.1),
                     idle: UInt64(load.cpu_ticks.2), nice: UInt64(load.cpu_ticks.3))
        defer { lastCPUTicks = ticks }
        guard let last = lastCPUTicks else { return }
        let busy = (ticks.user - last.user) + (ticks.system - last.system) + (ticks.nice - last.nice)
        let total = busy + (ticks.idle - last.idle)
        if total > 0 { cpuUsage = Double(busy) / Double(total) }
    }

    private func sampleRAM() {
        var size = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        var vm = vm_statistics64_data_t()
        let result = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(size)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &size)
            }
        }
        guard result == KERN_SUCCESS else { return }
        let pageSize = Double(vm_kernel_page_size)
        let used = (Double(vm.active_count) + Double(vm.wire_count) + Double(vm.compressor_page_count)) * pageSize
        let total = Double(ProcessInfo.processInfo.physicalMemory)
        ramUsage = min(1, used / total)
        ramUsedGB = used / 1_073_741_824
    }
}
