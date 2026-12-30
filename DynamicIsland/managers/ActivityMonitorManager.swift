/*
 * Atoll (DynamicIsland)
 * Copyright (C) 2024-2026 Atoll Contributors
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program. If not, see <https://www.gnu.org/licenses/>.
 */

import AppKit
import Combine
import Darwin
import Defaults
import Foundation
import IOKit

/// 内存压力档位，对应 `kern.memorystatus_vm_pressure_level`。
enum ActivityMemoryPressure: Equatable {
    case normal
    case warning
    case critical
}

/// 首页活动监视器一次性发布的数据快照。
///
/// 所有指标收进一个结构体，每秒只触发一次 `objectWillChange`，
/// 避免多个 `@Published` 连续刷新让 SwiftUI 重复计算卡片布局。
struct ActivitySnapshot: Equatable {
    var cpuUsage: Double = 0
    var cpuUser: Double = 0
    var cpuSystem: Double = 0
    var memoryUsage: Double = 0
    var memoryUsedBytes: UInt64 = 0
    var memoryTotalBytes: UInt64 = ProcessInfo.processInfo.physicalMemory
    var memorySwapBytes: UInt64 = 0
    var memoryPressure: ActivityMemoryPressure = .normal
    var networkDownload: Double = 0
    var networkUpload: Double = 0
    var diskRead: Double = 0
    var diskWrite: Double = 0
    var gpuUsage: Double = 0
    var gpuMemoryUsedBytes: UInt64 = 0
    var cpuTemperatureCelsius: Double?
    var gpuTemperatureCelsius: Double?
    var fanRPM: Double?
    var fanPercent: Double?
    var cpuHistory: [Double]
    var memoryHistory: [Double]
    var networkDownloadHistory: [Double]
    var networkUploadHistory: [Double]
    var diskReadHistory: [Double]
    var diskWriteHistory: [Double]
    var gpuHistory: [Double]
    var fanHistory: [Double]

    init(historyLength: Int) {
        let zeros = Array(repeating: 0.0, count: historyLength)
        cpuHistory = zeros
        memoryHistory = zeros
        networkDownloadHistory = zeros
        networkUploadHistory = zeros
        diskReadHistory = zeros
        diskWriteHistory = zeros
        gpuHistory = zeros
        fanHistory = zeros
    }
}

/// 当前机型可读取的传感器能力；nil 表示尚未探测，界面先按可用处理再按结果隐藏。
struct ActivitySensorCapabilities: Equatable {
    var gpuAvailable: Bool?
    var fanAvailable: Bool?
    var temperatureAvailable: Bool?

    var supportsGPU: Bool { gpuAvailable != false }
    var supportsFan: Bool { fanAvailable != false }
    var supportsTemperature: Bool { temperatureAvailable != false }
}

/// 进程列表中的一行。
struct ActivityProcess: Identifiable, Equatable, Sendable {
    let pid: Int32
    let name: String
    let cpuUsage: Double
    let memoryBytes: UInt64

    var id: Int32 { pid }
}

/// 活动监视器采样器。
///
/// 只有首页活动监视器实际显示时才启动采样，刘海合拢或切走页面即停止所有定时器；
/// 进程列表只在用户打开弹窗时独立刷新，避免常驻 `ps` 进程和后台唤醒。
@MainActor
final class ActivityMonitorManager: ObservableObject {
    static let shared = ActivityMonitorManager()

    static let historyLimit = 300

    @Published private(set) var snapshot = ActivitySnapshot(historyLength: historyLimit)
    @Published private(set) var capabilities = ActivitySensorCapabilities()
    @Published private(set) var topCPUProcesses: [ActivityProcess] = []
    @Published private(set) var topMemoryProcesses: [ActivityProcess] = []
    @Published private(set) var isSampling = false
    @Published private(set) var isRefreshingProcesses = false

    private var sampleTimer: Timer?
    private var processTimer: Timer?
    private var processRefreshInFlight = false
    private var cancellables = Set<AnyCancellable>()
    /// 过渡动画期间新旧视图可能短暂重叠；用令牌计数避免旧的 onDisappear 停掉新视图的采样。
    private var activeSamplingTokens: Set<UUID> = []
    private var activeProcessTokens: Set<UUID> = []

    /// `mach_host_self()` 每次调用都会新增一个 send right，长期运行必须在单例里缓存。
    private let hostPort: mach_port_t = mach_host_self()
    private let sensorQueue = DispatchQueue(label: "com.ebullioscopic.Atoll.activity-sensors", qos: .utility)
    private let smcReader = SMCSensorReader()
    private var latestSMC = SMCReading()
    private var capabilityProbeInFlight = false
    private var hasCompletedCapabilityProbe = false
    private var smcReadInFlight = false
    private var historyCapacity = 60

    private var previousCPULoad: host_cpu_load_info?
    private var previousNetwork: (bytesIn: UInt64, bytesOut: UInt64)?
    private var previousNetworkDate: Date?
    private var previousDisk: (read: UInt64, written: UInt64)?
    private var previousDiskDate: Date?

    private init() {
        Defaults.publisher(.activityMonitorRefreshInterval)
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.scheduleRepeatingTimer()
                }
            }
            .store(in: &cancellables)

        Publishers.MergeMany(
            Defaults.publisher(.showActivityMonitorHistory).map { _ in () }.eraseToAnyPublisher(),
            Defaults.publisher(.activityMonitorHistoryWindow).map { _ in () }.eraseToAnyPublisher(),
            Defaults.publisher(.activityMonitorRefreshInterval).map { _ in () }.eraseToAnyPublisher()
        )
        .sink { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.syncHistoryCapacity(force: true)
            }
        }
        .store(in: &cancellables)

        Defaults.publisher(.activityMonitorFanUnit)
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    var next = self.snapshot
                    next.fanHistory = Array(repeating: 0, count: self.historyCapacity)
                    self.snapshot = next
                }
            }
            .store(in: &cancellables)

        // 首页不再显示活动监视器时兜底停机，避免视图销毁异常时采样定时器残留。
        Publishers.MergeMany(
            Defaults.publisher(.showCalendar).map { _ in () }.eraseToAnyPublisher(),
            Defaults.publisher(.showActivityMonitor).map { _ in () }.eraseToAnyPublisher(),
            Defaults.publisher(.selectedHomeWidget).map { _ in () }.eraseToAnyPublisher()
        )
        .sink { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, resolvedHomeWidget() != .activityMonitor else { return }
                self.stopSampling()
            }
        }
            .store(in: &cancellables)

        syncHistoryCapacity(force: true)
    }

    // MARK: - 生命周期

    func startSampling(token: UUID) {
        activeSamplingTokens.insert(token)
        guard !isSampling else { return }
        isSampling = true
        resetBaselines()
        refreshSensorCapabilities()
        syncHistoryCapacity(force: false)
        // 先采一次瞬时值（内存、总容量），让首屏立即有内容；CPU/网络/磁盘的
        // 差值需要基线，等 0.4 秒后的第一次采样再显示。
        sample(isInitial: true)

        let quickTimer = Timer(timeInterval: 0.4, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isSampling else { return }
                self.sample()
                self.scheduleRepeatingTimer()
            }
        }
        RunLoop.main.add(quickTimer, forMode: .common)
        sampleTimer = quickTimer
    }

    func stopSampling(token: UUID) {
        activeSamplingTokens.remove(token)
        guard activeSamplingTokens.isEmpty else { return }
        stopSampling()
    }

    func stopSampling() {
        activeSamplingTokens.removeAll()
        guard isSampling else { return }
        isSampling = false
        sampleTimer?.invalidate()
        sampleTimer = nil
        stopProcessRefresh()
        resetBaselines()
    }

    /// 只探测一次当前 Mac 是否提供 GPU、风扇和温度传感器，供设置页隐藏无效配置。
    func refreshSensorCapabilities() {
        guard !capabilityProbeInFlight, !hasCompletedCapabilityProbe else { return }
        capabilityProbeInFlight = true

        let smcReader = self.smcReader
        sensorQueue.async { [weak self] in
            let reading = smcReader.prepareAndRead()
            let gpu = ActivityGPUSampler.sample()
            DispatchQueue.main.async {
                guard let self else { return }
                self.capabilityProbeInFlight = false
                self.hasCompletedCapabilityProbe = true
                self.capabilities = ActivitySensorCapabilities(
                    gpuAvailable: gpu != nil,
                    fanAvailable: reading.fanAvailable,
                    temperatureAvailable: reading.temperatureAvailable
                )
                self.latestSMC = reading
                if self.isSampling {
                    self.applySensorReadingToSnapshot(reading)
                }
            }
        }
    }

    private func scheduleRepeatingTimer() {
        guard isSampling else { return }
        sampleTimer?.invalidate()

        let interval = resolvedInterval()
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.sample()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        sampleTimer = timer
    }

    private func resolvedInterval() -> TimeInterval {
        min(max(Defaults[.activityMonitorRefreshInterval], 1), 10)
    }

    private func resetBaselines() {
        previousCPULoad = nil
        previousNetwork = nil
        previousNetworkDate = nil
        previousDisk = nil
        previousDiskDate = nil
        latestSMC = SMCReading()
        smcReadInFlight = false
    }

    // MARK: - 采样

    private func sample(isInitial: Bool = false) {
        var next = snapshot
        let now = Date()

        if let cpu = sampleCPU() {
            next.cpuUsage = cpu.usage
            next.cpuUser = cpu.user
            next.cpuSystem = cpu.system
        }

        if let memory = sampleMemory() {
            next.memoryUsage = memory.usage
            next.memoryUsedBytes = memory.used
            next.memoryTotalBytes = memory.total
            next.memorySwapBytes = memory.swap
            next.memoryPressure = memory.pressure
        }

        if Defaults[.showActivityMonitorNetwork], let network = snapshotNetwork() {
            if let previous = previousNetwork, let previousDate = previousNetworkDate {
                let elapsed = max(now.timeIntervalSince(previousDate), 0.001)
                let deltaIn = network.bytesIn >= previous.bytesIn ? network.bytesIn - previous.bytesIn : 0
                let deltaOut = network.bytesOut >= previous.bytesOut ? network.bytesOut - previous.bytesOut : 0
                next.networkDownload = Double(deltaIn) / elapsed / 1_048_576
                next.networkUpload = Double(deltaOut) / elapsed / 1_048_576
            }
            previousNetwork = network
            previousNetworkDate = now
        }

        if Defaults[.showActivityMonitorDisk], let disk = snapshotDiskIO() {
            if let previous = previousDisk, let previousDate = previousDiskDate {
                let elapsed = max(now.timeIntervalSince(previousDate), 0.001)
                let deltaRead = disk.read >= previous.read ? disk.read - previous.read : 0
                let deltaWritten = disk.written >= previous.written ? disk.written - previous.written : 0
                next.diskRead = Double(deltaRead) / elapsed / 1_048_576
                next.diskWrite = Double(deltaWritten) / elapsed / 1_048_576
            }
            previousDisk = disk
            previousDiskDate = now
        }

        if Defaults[.showActivityMonitorGPU] {
            if let gpu = ActivityGPUSampler.sample() {
                next.gpuUsage = min(max(gpu.usage, 0), 100)
                next.gpuMemoryUsedBytes = gpu.memoryBytes
            }
        }

        let needsSMC = Defaults[.showActivityMonitorFan]
            || (Defaults[.showActivityMonitorTemperature]
                && (Defaults[.showActivityMonitorGPU] || Defaults[.showActivityMonitorFan]))
        if needsSMC {
            applySMCReading(latestSMC, to: &next)
            scheduleSMCReadIfNeeded()
        } else {
            next.cpuTemperatureCelsius = nil
            next.gpuTemperatureCelsius = nil
            next.fanRPM = nil
            next.fanPercent = nil
        }

        let historyLimit = historyCapacity
        if isInitial {
            appendHistory(&next.memoryHistory, next.memoryUsage, limit: historyLimit)
        } else {
            appendHistory(&next.cpuHistory, next.cpuUsage, limit: historyLimit)
            appendHistory(&next.memoryHistory, next.memoryUsage, limit: historyLimit)
            appendHistory(&next.networkDownloadHistory, next.networkDownload, limit: historyLimit)
            appendHistory(&next.networkUploadHistory, next.networkUpload, limit: historyLimit)
            appendHistory(&next.diskReadHistory, next.diskRead, limit: historyLimit)
            appendHistory(&next.diskWriteHistory, next.diskWrite, limit: historyLimit)
            appendHistory(&next.gpuHistory, next.gpuUsage, limit: historyLimit)
            let fanValue = Defaults[.activityMonitorFanUnit] == .percent
                ? (next.fanPercent ?? 0)
                : (next.fanRPM ?? 0)
            appendHistory(&next.fanHistory, fanValue, limit: historyLimit)
        }

        snapshot = next
    }

    private func appendHistory(_ history: inout [Double], _ value: Double, limit: Int) {
        if history.count >= limit {
            history.removeFirst(history.count - limit + 1)
        }
        history.append(value)
    }

    private func resolvedHistoryCapacity() -> Int {
        let interval = max(resolvedInterval(), 0.5)
        let window = max(Defaults[.activityMonitorHistoryWindow], 5)
        return min(Self.historyLimit, max(2, Int((window / interval).rounded())))
    }

    private func syncHistoryCapacity(force: Bool) {
        let capacity = resolvedHistoryCapacity()
        guard force || capacity != historyCapacity else { return }
        historyCapacity = capacity

        var next = snapshot
        next.cpuHistory = Array(next.cpuHistory.suffix(capacity))
        next.memoryHistory = Array(next.memoryHistory.suffix(capacity))
        next.networkDownloadHistory = Array(next.networkDownloadHistory.suffix(capacity))
        next.networkUploadHistory = Array(next.networkUploadHistory.suffix(capacity))
        next.diskReadHistory = Array(next.diskReadHistory.suffix(capacity))
        next.diskWriteHistory = Array(next.diskWriteHistory.suffix(capacity))
        next.gpuHistory = Array(next.gpuHistory.suffix(capacity))
        next.fanHistory = Array(next.fanHistory.suffix(capacity))
        snapshot = next
    }

    private func applySMCReading(_ reading: SMCReading, to snapshot: inout ActivitySnapshot) {
        guard reading.temperatureAvailable || reading.fanAvailable else { return }
        if Defaults[.showActivityMonitorTemperature], reading.temperatureAvailable {
            snapshot.cpuTemperatureCelsius = reading.cpuTemperature
            snapshot.gpuTemperatureCelsius = reading.gpuTemperature
        }
        if Defaults[.showActivityMonitorFan], reading.fanAvailable {
            snapshot.fanRPM = reading.fanRPM
            snapshot.fanPercent = reading.fanPercent
        }
    }

    private func applySensorReadingToSnapshot(_ reading: SMCReading) {
        var next = snapshot
        applySMCReading(reading, to: &next)
        snapshot = next
    }

    private func scheduleSMCReadIfNeeded() {
        guard !smcReadInFlight else { return }
        smcReadInFlight = true
        let smcReader = self.smcReader
        sensorQueue.async { [weak self] in
            let reading = smcReader.read()
            DispatchQueue.main.async {
                guard let self else { return }
                self.smcReadInFlight = false
                self.latestSMC = reading
                if reading.temperatureAvailable {
                    self.capabilities.temperatureAvailable = true
                }
                if reading.fanAvailable {
                    self.capabilities.fanAvailable = true
                }
                if self.isSampling {
                    self.applySensorReadingToSnapshot(reading)
                }
            }
        }
    }

    private func sampleCPU() -> (usage: Double, user: Double, system: Double)? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(
            MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size
        )
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(hostPort, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        defer { previousCPULoad = info }
        guard let previous = previousCPULoad else { return nil }

        // user 与 nice 合并统计，和活动监视器展示口径一致。
        let userTicks = Double(info.cpu_ticks.0 &- previous.cpu_ticks.0)
            + Double(info.cpu_ticks.3 &- previous.cpu_ticks.3)
        let systemTicks = Double(info.cpu_ticks.1 &- previous.cpu_ticks.1)
        let idleTicks = Double(info.cpu_ticks.2 &- previous.cpu_ticks.2)
        let total = userTicks + systemTicks + idleTicks
        guard total > 0 else { return nil }

        let user = min(max(userTicks / total * 100, 0), 100)
        let system = min(max(systemTicks / total * 100, 0), 100)
        let busy = min(max(user + system, 0), 100)
        return (busy, user, system)
    }

    private func sampleMemory() -> (usage: Double, used: UInt64, total: UInt64, swap: UInt64, pressure: ActivityMemoryPressure)? {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(
            MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size
        )
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(hostPort, HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }

        let pageSize = UInt64(vm_kernel_page_size)
        let active = UInt64(stats.active_count) * pageSize
        let inactive = UInt64(stats.inactive_count) * pageSize
        let speculative = UInt64(stats.speculative_count) * pageSize
        let wired = UInt64(stats.wire_count) * pageSize
        let compressed = UInt64(stats.compressor_page_count) * pageSize
        let purgeable = UInt64(stats.purgeable_count) * pageSize
        let external = UInt64(stats.external_page_count) * pageSize

        let total = ProcessInfo.processInfo.physicalMemory
        guard total > 0 else { return nil }

        // 减去可回收的文件缓存，结果更接近活动监视器的“已用内存”。
        let usedBeforeCache = active + inactive + speculative + wired + compressed
        let cache = purgeable + external
        let used = min(total, usedBeforeCache > cache ? usedBeforeCache - cache : 0)

        var pressureRaw: Int32 = 0
        var pressureSize = MemoryLayout<Int32>.size
        sysctlbyname("kern.memorystatus_vm_pressure_level", &pressureRaw, &pressureSize, nil, 0)
        let pressure: ActivityMemoryPressure
        switch pressureRaw {
        case 2: pressure = .warning
        case 4: pressure = .critical
        default: pressure = .normal
        }

        var swapUsage = xsw_usage()
        var swapSize = MemoryLayout<xsw_usage>.size
        sysctlbyname("vm.swapusage", &swapUsage, &swapSize, nil, 0)

        return (
            Double(used) / Double(total) * 100,
            used,
            total,
            UInt64(swapUsage.xsu_used),
            pressure
        )
    }

    private func snapshotNetwork() -> (bytesIn: UInt64, bytesOut: UInt64)? {
        var interfaces: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&interfaces) == 0, let first = interfaces else { return nil }
        defer { freeifaddrs(first) }

        var bytesIn: UInt64 = 0
        var bytesOut: UInt64 = 0
        var pointer: UnsafeMutablePointer<ifaddrs>? = first
        while let current = pointer {
            let interface = current.pointee
            let name = String(cString: interface.ifa_name)
            if interface.ifa_addr?.pointee.sa_family == UInt8(AF_LINK),
               name.hasPrefix("en") || name.contains("Wi-Fi"),
               let data = interface.ifa_data?.assumingMemoryBound(to: if_data.self) {
                bytesIn &+= UInt64(data.pointee.ifi_ibytes)
                bytesOut &+= UInt64(data.pointee.ifi_obytes)
            }
            pointer = interface.ifa_next
        }
        return (bytesIn, bytesOut)
    }

    private func snapshotDiskIO() -> (read: UInt64, written: UInt64)? {
        var iterator: io_iterator_t = 0
        let matching = IOServiceMatching("IOStorage")
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else {
            return nil
        }
        defer { IOObjectRelease(iterator) }

        var read: UInt64 = 0
        var written: UInt64 = 0
        var service = IOIteratorNext(iterator)
        while service != 0 {
            defer {
                IOObjectRelease(service)
                service = IOIteratorNext(iterator)
            }

            var propertiesRef: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(service, &propertiesRef, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                  let properties = propertiesRef?.takeRetainedValue() as? [String: Any],
                  let statistics = properties["Statistics"] as? [String: Any] else {
                continue
            }

            if let value = statistics["Bytes read from block device"] as? NSNumber {
                read &+= value.uint64Value
            }
            if let value = statistics["Bytes written to block device"] as? NSNumber {
                written &+= value.uint64Value
            }
        }
        return (read, written)
    }

    // MARK: - 进程列表

    func startProcessRefresh(token: UUID) {
        activeProcessTokens.insert(token)
        guard processTimer == nil else { return }
        refreshProcesses()

        let timer = Timer(timeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshProcesses()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        processTimer = timer
    }

    func stopProcessRefresh(token: UUID) {
        activeProcessTokens.remove(token)
        guard activeProcessTokens.isEmpty else { return }
        stopProcessRefresh()
    }

    func stopProcessRefresh() {
        activeProcessTokens.removeAll()
        processTimer?.invalidate()
        processTimer = nil
    }

    func refreshProcesses() {
        guard !processRefreshInFlight else { return }
        processRefreshInFlight = true
        isRefreshingProcesses = true

        Task.detached(priority: .utility) { [weak self] in
            let all = Self.readProcesses()
            let byCPU = Array(all.sorted { $0.cpuUsage > $1.cpuUsage }.prefix(12))
            let byMemory = Array(all.sorted { $0.memoryBytes > $1.memoryBytes }.prefix(12))

            await MainActor.run { [weak self] in
                guard let self else { return }
                self.topCPUProcesses = byCPU
                self.topMemoryProcesses = byMemory
                self.processRefreshInFlight = false
                self.isRefreshingProcesses = false
            }
        }
    }

    /// 结束指定进程；拒绝 PID 0/1 与 Atoll 自身，返回是否已成功发送终止信号。
    @discardableResult
    func terminateProcess(_ process: ActivityProcess) -> Bool {
        guard process.pid > 1, process.pid != getpid() else { return false }
        guard kill(process.pid, SIGTERM) == 0 else { return false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            self?.refreshProcesses()
        }
        return true
    }

    private nonisolated static func readProcesses() -> [ActivityProcess] {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/ps")
        task.arguments = ["-Aceo", "pid,pcpu,rss,comm"]

        let outputPipe = Pipe()
        task.standardOutput = outputPipe
        task.standardError = FileHandle.nullDevice

        do {
            try task.run()
        } catch {
            return []
        }

        let data = outputPipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        guard let output = String(data: data, encoding: .utf8) else { return [] }

        var results: [ActivityProcess] = []
        results.reserveCapacity(256)
        for line in output.split(separator: "\n").dropFirst() {
            let parts = line.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true)
            guard parts.count == 4,
                  let pid = Int32(parts[0]),
                  let cpu = Double(parts[1].replacingOccurrences(of: ",", with: ".")),
                  let rssKB = UInt64(parts[2]) else { continue }
            let name = String(parts[3]).trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty else { continue }
            // ps 的 RSS 单位是 KB。
            results.append(ActivityProcess(pid: pid, name: name, cpuUsage: cpu, memoryBytes: rssKB * 1024))
        }
        return results
    }
}

/// 活动监视器用到的轻量格式化，避免每秒创建 `ByteCountFormatter` / `NumberFormatter`。
enum ActivityMonitorFormat {
    static func percent(_ value: Double, fractionDigits: Int = 1) -> String {
        String(format: "%.\(fractionDigits)f%%", value.isFinite ? max(0, value) : 0)
    }

    static func bytes(_ value: UInt64) -> String {
        let gb = Double(value) / 1_073_741_824
        if gb >= 1 {
            return String(format: "%.1f GB", gb)
        }
        let mb = Double(value) / 1_048_576
        if mb >= 1 {
            return String(format: "%.0f MB", mb)
        }
        return String(format: "%.0f KB", Double(value) / 1_024)
    }

    static func throughput(_ megabytesPerSecond: Double) -> String {
        let value = megabytesPerSecond.isFinite ? max(0, megabytesPerSecond) : 0
        if value >= 1 {
            return String(format: "%.1f MB/s", value)
        }
        let kb = value * 1_024
        if kb >= 1 {
            return String(format: "%.0f KB/s", kb)
        }
        return "0 KB/s"
    }

    /// 紧凑卡片空间有限，省略 “/s” 与低位小数。
    static func compactThroughput(_ megabytesPerSecond: Double) -> String {
        let value = megabytesPerSecond.isFinite ? max(0, megabytesPerSecond) : 0
        if value >= 1 {
            return String(format: "%.1fM", value)
        }
        let kb = value * 1_024
        if kb >= 1 {
            return String(format: "%.0fK", kb)
        }
        return "0"
    }

    static func compactBytes(_ value: UInt64) -> String {
        let gb = Double(value) / 1_073_741_824
        if gb >= 1 {
            return String(format: "%.1fG", gb)
        }
        return String(format: "%.0fM", Double(value) / 1_048_576)
    }

    static func temperature(_ celsius: Double, unit: ActivityTemperatureUnit) -> String {
        let value = unit.convert(celsius: celsius)
        return String(format: "%.0f%@", value, unit.title)
    }

    static func fan(_ rpm: Double) -> String {
        String(format: "%.0f RPM", max(0, rpm))
    }
}

// MARK: - GPU 与 AppleSMC 传感器

private struct ActivityGPUReading {
    let usage: Double
    let memoryBytes: UInt64
}

private enum ActivityGPUSampler {
    static func sample() -> ActivityGPUReading? {
        var iterator: io_iterator_t = 0
        let matching = IOServiceMatching("IOAccelerator")
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else {
            return nil
        }
        defer { IOObjectRelease(iterator) }

        var bestUsage: Double?
        var memoryBytes: UInt64 = 0
        var service = IOIteratorNext(iterator)
        while service != 0 {
            defer {
                IOObjectRelease(service)
                service = IOIteratorNext(iterator)
            }

            var propertiesRef: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(
                service,
                &propertiesRef,
                kCFAllocatorDefault,
                0
            ) == KERN_SUCCESS,
                let properties = propertiesRef?.takeRetainedValue() as? [String: Any],
                let statistics = properties["PerformanceStatistics"] as? [String: Any]
            else { continue }

            let utilization = ["Device Utilization %", "Renderer Utilization %", "Tiler Utilization %"]
                .compactMap { (statistics[$0] as? NSNumber)?.doubleValue }
                .max()
            if let utilization {
                bestUsage = max(bestUsage ?? 0, utilization)
            }
            if let memory = (statistics["In use system memory"] as? NSNumber)?.uint64Value {
                memoryBytes = max(memoryBytes, memory)
            }
        }

        guard let bestUsage else { return nil }
        return ActivityGPUReading(
            usage: min(max(bestUsage, 0), 100),
            memoryBytes: memoryBytes
        )
    }
}

private struct SMCReading {
    var cpuTemperature: Double?
    var gpuTemperature: Double?
    var fanRPM: Double?
    var fanPercent: Double?
    var fanAvailable = false
    var temperatureAvailable = false
}

private struct SMCKeyDescriptor {
    let key: UInt32
    let size: UInt32
    let type: UInt32
    let attributes: UInt8
    let typeString: String
}

/// 读取 AppleSMC 的温度与风扇。仅在活动监视器需要对应指标时调用，
/// 所有 IOKit 调用都在专用串行队列中执行，避免阻塞主线程。
private final class SMCSensorReader: @unchecked Sendable {
    private var connection: io_connect_t = 0
    private var prepared = false
    private var cpuTemperatureKeys: [SMCKeyDescriptor] = []
    private var gpuTemperatureKeys: [SMCKeyDescriptor] = []
    private var fanCurrentKey: SMCKeyDescriptor?
    private var fanMaximumKey: SMCKeyDescriptor?
    private var hasFan = false

    deinit {
        if connection != 0 {
            IOServiceClose(connection)
        }
    }

    func prepareAndRead() -> SMCReading {
        ensureConnection()
        guard connection != 0 else { return SMCReading() }
        if !prepared {
            prepareLocked()
        }
        return readLocked()
    }

    func read() -> SMCReading {
        ensureConnection()
        guard connection != 0 else { return SMCReading() }
        if !prepared {
            prepareLocked()
        }
        return readLocked()
    }

    private func ensureConnection() {
        guard connection == 0 else { return }
        guard let matching = IOServiceMatching("AppleSMC") else { return }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard service != 0 else { return }
        defer { IOObjectRelease(service) }

        var conn: io_connect_t = 0
        let result = IOServiceOpen(service, mach_task_self_, 0, &conn)
        if result == KERN_SUCCESS {
            connection = conn
        }
    }

    private func prepareLocked() {
        prepared = true
        guard let rawKeyCount = readNumericKey(Self.keyValue("#KEY")),
              rawKeyCount > 0 else { return }
        let keyCount = min(Int(rawKeyCount), 4_000)
        let fanKeys: Set<UInt32> = [
            Self.keyValue("FNum"),
            Self.keyValue("F0Ac"),
            Self.keyValue("F0Mx"),
            Self.keyValue("F0Mn")
        ]

        var cpuCandidates: [SMCKeyDescriptor] = []
        var gpuCandidates: [SMCKeyDescriptor] = []
        var descriptorsByKey: [UInt32: SMCKeyDescriptor] = [:]

        for index in 0..<keyCount {
            guard let key = readKey(at: index) else { continue }
            let name = Self.keyString(key)
            let isCPU = name.hasPrefix("Tp") || name.hasPrefix("Tc")
            let isGPU = name.hasPrefix("Tg") || name.hasPrefix("TG")
            let isFanKey = fanKeys.contains(key)
            guard isCPU || isGPU || isFanKey else { continue }
            guard let descriptor = descriptor(for: key) else { continue }
            descriptorsByKey[key] = descriptor
            if isCPU {
                cpuCandidates.append(descriptor)
            } else if isGPU {
                gpuCandidates.append(descriptor)
            }
        }

        let sortedCPU = cpuCandidates.sorted { Self.keyString($0.key) < Self.keyString($1.key) }
        let sortedGPU = gpuCandidates.sorted { Self.keyString($0.key) < Self.keyString($1.key) }
        let performanceCPU = sortedCPU.filter { Self.keyString($0.key).hasPrefix("Tp") }
        let coreCPU = sortedCPU.filter { Self.keyString($0.key).hasPrefix("Tc") }
        cpuTemperatureKeys = Array((performanceCPU.isEmpty ? coreCPU : performanceCPU).prefix(4))
        gpuTemperatureKeys = Array(sortedGPU.prefix(4))

        if let fanCountDescriptor = descriptorsByKey[Self.keyValue("FNum")],
           let fanCount = readNumeric(descriptor: fanCountDescriptor),
           fanCount >= 1,
           let current = descriptorsByKey[Self.keyValue("F0Ac")] {
            hasFan = true
            fanCurrentKey = current
            fanMaximumKey = descriptorsByKey[Self.keyValue("F0Mx")]
        }
    }

    private func readLocked() -> SMCReading {
        let cpuTemperature = averageTemperature(for: cpuTemperatureKeys)
        let gpuTemperature = averageTemperature(for: gpuTemperatureKeys)
        var fanRPM: Double?
        var fanPercent: Double?

        if hasFan, let fanCurrentKey, let current = readNumeric(descriptor: fanCurrentKey) {
            let clampedRPM = min(max(current, 0), 20_000)
            fanRPM = clampedRPM
            if let fanMaximumKey,
               let maximum = readNumeric(descriptor: fanMaximumKey),
               maximum > 0 {
                fanPercent = min(max(clampedRPM / maximum * 100, 0), 100)
            }
        }

        return SMCReading(
            cpuTemperature: cpuTemperature,
            gpuTemperature: gpuTemperature,
            fanRPM: fanRPM,
            fanPercent: fanPercent,
            fanAvailable: hasFan,
            temperatureAvailable: !cpuTemperatureKeys.isEmpty || !gpuTemperatureKeys.isEmpty
        )
    }

    private func averageTemperature(for descriptors: [SMCKeyDescriptor]) -> Double? {
        var total = 0.0
        var count = 0
        for descriptor in descriptors {
            guard let value = readNumeric(descriptor: descriptor),
                  value >= 5,
                  value <= 125 else { continue }
            total += value
            count += 1
        }
        return count > 0 ? total / Double(count) : nil
    }

    private func readNumericKey(_ key: UInt32) -> Double? {
        guard let descriptor = descriptor(for: key) else { return nil }
        return readNumeric(descriptor: descriptor)
    }

    private func descriptor(for key: UInt32) -> SMCKeyDescriptor? {
        var input = [UInt8](repeating: 0, count: 80)
        input.withUnsafeMutableBytes { raw in
            raw.storeBytes(of: key, toByteOffset: 0, as: UInt32.self)
            raw[42] = 9
        }
        let (output, result) = callStruct(input)
        guard result == KERN_SUCCESS, output[40] == 0 else { return nil }

        let size = output.withUnsafeBytes {
            $0.loadUnaligned(fromByteOffset: 28, as: UInt32.self)
        }
        let type = output.withUnsafeBytes {
            $0.loadUnaligned(fromByteOffset: 32, as: UInt32.self)
        }
        let attributes = output[36]
        guard size > 0, size <= 32, (attributes & 0x80) != 0 else { return nil }
        return SMCKeyDescriptor(
            key: key,
            size: size,
            type: type,
            attributes: attributes,
            typeString: Self.typeString(type)
        )
    }

    private func readNumeric(descriptor: SMCKeyDescriptor) -> Double? {
        guard let bytes = readBytes(descriptor: descriptor) else { return nil }
        return Self.numericValue(bytes: bytes, type: descriptor.typeString)
    }

    private func readBytes(descriptor: SMCKeyDescriptor) -> [UInt8]? {
        var input = [UInt8](repeating: 0, count: 80)
        input.withUnsafeMutableBytes { raw in
            raw.storeBytes(of: descriptor.key, toByteOffset: 0, as: UInt32.self)
            raw[42] = 5
            raw.storeBytes(of: descriptor.size, toByteOffset: 28, as: UInt32.self)
            raw.storeBytes(of: descriptor.type, toByteOffset: 32, as: UInt32.self)
            raw[36] = descriptor.attributes
        }
        let (output, result) = callStruct(input)
        guard result == KERN_SUCCESS, output[40] == 0 else { return nil }
        let start = 48
        let end = start + Int(descriptor.size)
        guard end <= output.count else { return nil }
        return Array(output[start..<end])
    }

    private func readKey(at index: Int) -> UInt32? {
        var input = [UInt8](repeating: 0, count: 80)
        input.withUnsafeMutableBytes { raw in
            raw[42] = 8
            raw.storeBytes(of: UInt32(index), toByteOffset: 44, as: UInt32.self)
        }
        let (output, result) = callStruct(input)
        guard result == KERN_SUCCESS else { return nil }
        return output.withUnsafeBytes {
            $0.loadUnaligned(fromByteOffset: 0, as: UInt32.self)
        }
    }

    private func callStruct(_ input: [UInt8]) -> ([UInt8], kern_return_t) {
        var output = [UInt8](repeating: 0, count: 80)
        var outputSize = output.count
        let result = input.withUnsafeBytes { inputRaw in
            output.withUnsafeMutableBytes { outputRaw in
                IOConnectCallStructMethod(
                    connection,
                    2,
                    inputRaw.baseAddress,
                    80,
                    outputRaw.baseAddress,
                    &outputSize
                )
            }
        }
        return (output, result)
    }

    private static func numericValue(bytes: [UInt8], type: String) -> Double? {
        switch type {
        case "flt ":
            guard bytes.count >= 4 else { return nil }
            return Double(bytes.withUnsafeBytes { $0.loadUnaligned(as: Float.self) })
        case "sp78":
            guard bytes.count >= 2 else { return nil }
            let raw = UInt16(bytes[0]) << 8 | UInt16(bytes[1])
            return Double(Int16(bitPattern: raw)) / 256
        case "fpe2":
            guard bytes.count >= 2 else { return nil }
            let raw = UInt16(bytes[0]) << 8 | UInt16(bytes[1])
            return Double(raw) / 4
        case "ui8 ":
            guard let first = bytes.first else { return nil }
            return Double(first)
        case "ui16":
            guard bytes.count >= 2 else { return nil }
            return Double(UInt16(bytes[0]) << 8 | UInt16(bytes[1]))
        case "ui32":
            guard bytes.count >= 4 else { return nil }
            let raw = UInt32(bytes[0]) << 24
                | UInt32(bytes[1]) << 16
                | UInt32(bytes[2]) << 8
                | UInt32(bytes[3])
            return Double(raw)
        default:
            return nil
        }
    }

    private static func keyString(_ key: UInt32) -> String {
        let bytes = [
            UInt8((key >> 24) & 0xff),
            UInt8((key >> 16) & 0xff),
            UInt8((key >> 8) & 0xff),
            UInt8(key & 0xff)
        ]
        return String(bytes: bytes, encoding: .ascii) ?? ""
    }

    private static func typeString(_ type: UInt32) -> String {
        keyString(type)
    }

    private static func keyValue(_ value: String) -> UInt32 {
        let bytes = Array(value.utf8)
        guard bytes.count == 4 else { return 0 }
        return UInt32(bytes[0]) << 24
            | UInt32(bytes[1]) << 16
            | UInt32(bytes[2]) << 8
            | UInt32(bytes[3])
    }
}
