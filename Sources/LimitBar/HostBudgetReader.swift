import Darwin
import Foundation
import LimitBarKit

/// Strictly read-only host-budget reader for Roomies (`LimitBar`).
///
/// Guarantees:
/// - Spawns **zero** subprocesses and mutates **zero** files or LaunchAgents.
/// - Stat-gates `host-budget.v1.json` by `(mtime, size)` and watches its parent directory with
///   `DispatchSourceFileSystemObject` (`O_EVTONLY`) so atomic status updates render without polling.
/// - Before Checkpoint 3 live daemon migration, falls back in-process to read-only Darwin syscalls
///   (`sysctlbyname("vm.swapusage")`, `getloadavg`, `statvfs`, and `O_RDONLY` `flock(LOCK_SH | LOCK_NB)`
///   slot-lock probing) so the pill is immediately useful today.
final class HostBudgetReader {
    private struct FileStamp: Equatable {
        var mtimeSec: Int
        var mtimeNsec: Int
        var size: Int64
    }

    private let explicitPath: String?
    private let defaultFilePath: String
    private var lastStamp: FileStamp?
    private var cachedFileSnapshot: HostBudgetSnapshot?
    private var lastFallbackAt: Date = .distantPast
    private var cachedFallbackSnapshot: HostBudgetSnapshot?

    private var dirFD: Int32 = -1
    private var dirSource: DispatchSourceFileSystemObject?
    private var debounceWork: DispatchWorkItem?

    init() {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "-hostBudgetPath"), i + 1 < args.count {
            explicitPath = args[i + 1]
        } else if let env = ProcessInfo.processInfo.environment["ROOMIES_HOST_BUDGET_PATH"], !env.isEmpty {
            explicitPath = env
        } else {
            explicitPath = nil
        }
        defaultFilePath = "\(Paths.cache)/host-budget.v1.json"
    }

    deinit {
        stopWatching()
    }

    var targetFilePath: String? {
        if let explicitPath {
            return explicitPath == "none" ? nil : explicitPath
        }
        return defaultFilePath
    }

    func startWatching(onChange: @escaping () -> Void) {
        stopWatching()
        guard let filePath = targetFilePath else { return }
        let parentDir = (filePath as NSString).deletingLastPathComponent
        let fd = Darwin.open(parentDir, O_EVTONLY)
        guard fd >= 0 else { return }
        dirFD = fd
        let src = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .delete, .extend],
            queue: .main
        )
        src.setEventHandler { [weak self] in
            guard let self else { return }
            self.debounceWork?.cancel()
            let work = DispatchWorkItem { onChange() }
            self.debounceWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
        }
        src.setCancelHandler {
            Darwin.close(fd)
        }
        dirSource = src
        src.resume()
    }

    func stopWatching() {
        debounceWork?.cancel()
        debounceWork = nil
        if let src = dirSource {
            dirSource = nil
            dirFD = -1
            src.cancel()
        } else if dirFD >= 0 {
            Darwin.close(dirFD)
            dirFD = -1
        }
    }

    func read(force: Bool = false) -> HostBudgetSnapshot? {
        #if DEBUG
        if CommandLine.arguments.contains("--no-host-budget") {
            return nil
        }
        #endif
        guard let filePath = targetFilePath else {
            return nil
        }
        if let snap = readStatGatedJSON(at: filePath, force: force) {
            return snap
        }
        // When an explicit fixture/override path is given, never mask a missing/malformed file with live host syscalls.
        if explicitPath != nil {
            return nil
        }
        #if DEBUG
        if CommandLine.arguments.contains("--fixture-static") {
            return nil
        }
        #endif
        let now = Date()
        if !force, let cached = cachedFallbackSnapshot, now.timeIntervalSince(lastFallbackAt) < 5.0 {
            return cached
        }
        let sampled = Self.sampleLiveDarwinFallback(now: now)
        lastFallbackAt = now
        cachedFallbackSnapshot = sampled
        return sampled
    }

    private func readStatGatedJSON(at path: String, force: Bool) -> HostBudgetSnapshot? {
        var st = stat()
        guard stat(path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG, st.st_size > 0 else {
            lastStamp = nil
            cachedFileSnapshot = nil
            return nil
        }
        let stamp = FileStamp(
            mtimeSec: st.st_mtimespec.tv_sec,
            mtimeNsec: st.st_mtimespec.tv_nsec,
            size: st.st_size
        )
        if !force, stamp == lastStamp, let cached = cachedFileSnapshot {
            return cached
        }
        guard st.st_size <= Int64(HostBudgetContract.maxPayloadBytes),
              let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let decoded = try? HostBudgetCodec.decode(data) else {
            return cachedFileSnapshot
        }
        lastStamp = stamp
        cachedFileSnapshot = decoded
        return decoded
    }

    // MARK: - Pure in-process read-only Darwin fallback (0 subprocesses, 0 writes)

    private static func clampMetric(_ value: Double, max upper: Double) -> Double {
        guard value.isFinite, value > 0 else { return 0 }
        return min(value, upper)
    }

    static func sampleLiveDarwinFallback(now: Date = Date()) -> HostBudgetSnapshot {
        let rawSwap = readSwapGiB()
        let swapUsedGiB = clampMetric(rawSwap.used, max: HostBudgetContract.maxStorageGiB)
        let swapTotalGiB = clampMetric(rawSwap.total, max: HostBudgetContract.maxStorageGiB)
        let load1 = clampMetric(readLoad1(), max: HostBudgetContract.maxLoadAverage)
        let ncpu = min(max(1, readCPUCount()), HostBudgetContract.maxCount)
        let internalFreeGiB = clampMetric(readVolumeFreeGiB(path: "/") ?? 0, max: HostBudgetContract.maxStorageGiB)
        let seagateMounted = isDistinctMountedVolume(path: "/Volumes/Seagate")
        let seagateFreeGiB = seagateMounted
            ? clampMetric(readVolumeFreeGiB(path: "/Volumes/Seagate") ?? 0, max: HostBudgetContract.maxStorageGiB)
            : 0

        let coordRoot: String = {
            if let env = ProcessInfo.processInfo.environment["COUNCIL_BUILD_COORD_ROOT"], !env.isEmpty {
                return env
            }
            if seagateMounted {
                return "/Volumes/Seagate/Developer/DerivedData-Agents/build-coord.noindex"
            }
            return "\(CLI.home)/.local/state/council-build-coord.noindex"
        }()

        let activeSlots = countLockedFilesReadOnly(in: "\(coordRoot)/locks/slots")
        let activeTargets = countLockedFilesReadOnly(in: "\(coordRoot)/locks/targets")
        let eval = HostBudgetPolicy.evaluate(
            internalFreeGiB: internalFreeGiB,
            seagateMounted: seagateMounted,
            seagateFreeGiB: seagateFreeGiB,
            swapUsedGiB: swapUsedGiB,
            load1: load1,
            ncpu: ncpu
        )
        let mcpPool = readSoakMCPPoolReadOnly(now: now)

        return HostBudgetSnapshot(
            generatedAt: now,
            tier: eval.tier,
            reason: eval.reason,
            builds: HostBudgetBuilds(
                activeSlots: activeSlots,
                allowedSlots: eval.allowedSlots,
                activeTargets: activeTargets,
                compilerJobs: eval.compilerJobs,
                scratchTarget: eval.scratchTarget
            ),
            host: HostBudgetHost(
                internalFreeGiB: (internalFreeGiB * 100).rounded() / 100,
                seagateMounted: seagateMounted,
                seagateFreeGiB: (seagateFreeGiB * 100).rounded() / 100,
                swapUsedGiB: (swapUsedGiB * 100).rounded() / 100,
                swapTotalGiB: (swapTotalGiB * 100).rounded() / 100,
                load1: (load1 * 100).rounded() / 100,
                ncpu: ncpu
            ),
            mcpPool: mcpPool
        )
    }

    private static func readSwapGiB() -> (used: Double, total: Double) {
        var usage = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        guard sysctlbyname("vm.swapusage", &usage, &size, nil, 0) == 0 else {
            return (0, 0)
        }
        let gib = Double(1024 * 1024 * 1024)
        return (Double(usage.xsu_used) / gib, Double(usage.xsu_total) / gib)
    }

    private static func readLoad1() -> Double {
        var load: Double = 0
        guard Darwin.getloadavg(&load, 1) == 1 else { return 0 }
        return max(0, load)
    }

    private static func readCPUCount() -> Int {
        var count: Int32 = 0
        var size = MemoryLayout<Int32>.size
        if sysctlbyname("hw.ncpu", &count, &size, nil, 0) == 0, count > 0 {
            return Int(count)
        }
        return max(1, ProcessInfo.processInfo.activeProcessorCount)
    }

    private static func isDistinctMountedVolume(path: String) -> Bool {
        var rootStat = stat()
        var volStat = stat()
        guard stat("/", &rootStat) == 0,
              stat(path, &volStat) == 0,
              (volStat.st_mode & S_IFMT) == S_IFDIR else {
            return false
        }
        return rootStat.st_dev != volStat.st_dev
    }

    private static func readVolumeFreeGiB(path: String) -> Double? {
        var vfs = statvfs()
        guard statvfs(path, &vfs) == 0 else { return nil }
        let bytes = Double(vfs.f_bavail) * Double(vfs.f_frsize)
        return bytes / Double(1024 * 1024 * 1024)
    }

    /// Probes existing `.lock` files with `O_RDONLY` + non-blocking shared `flock` (`LOCK_SH | LOCK_NB`),
    /// releasing immediately and never creating or modifying any lock file.
    static func countLockedFilesReadOnly(in directory: String) -> Int {
        guard let entries = try? FileManager.default.contentsOfDirectory(atPath: directory) else {
            return 0
        }
        var active = 0
        for name in entries where name.hasSuffix(".lock") {
            let full = "\(directory)/\(name)"
            let fd = Darwin.open(full, O_RDONLY | O_NONBLOCK)
            guard fd >= 0 else { continue }
            defer { Darwin.close(fd) }
            if flock(fd, LOCK_SH | LOCK_NB) == 0 {
                _ = flock(fd, LOCK_UN)
            } else if errno == EWOULDBLOCK || errno == EAGAIN {
                active += 1
            }
        }
        return active
    }

    /// Optionally surfaces CP2's isolated heavy MCP multiplexer soak status if running and recently updated,
    /// without touching or signaling any soak process.
    private static func readSoakMCPPoolReadOnly(now: Date) -> HostBudgetMCPPool? {
        let candidatePaths = [
            "/Volumes/Seagate/Developer/HostResourceSoak-CP2-Qualifying-20261230.noindex/mcp-shim-soak/latest_status.json",
            "/Volumes/Seagate/Developer/HostResourceSoak-CP2-20261229.noindex/mcp-shim-soak/latest_status.json",
        ]
        var activeObj: [String: Any]?
        for path in candidatePaths {
            var st = stat()
            guard stat(path, &st) == 0,
                  (st.st_mode & S_IFMT) == S_IFREG,
                  st.st_size > 0,
                  st.st_size <= 65_536 else {
                continue
            }
            let mtime = Date(timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec))
            guard now.timeIntervalSince(mtime) <= 5 * 60,
                  let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
                  let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  (obj["status"] as? String) == "running" else {
                continue
            }
            activeObj = obj
            break
        }
        guard let obj = activeObj else {
            return nil
        }
        let rusage = (obj["rusage"] as? [String: Any]) ?? [:]
        let rawBackendFootprint = ((rusage["backend"] as? [String: Any])?["phys_footprint_mib"] as? Double) ?? 0
        let rawMuxFootprint = (rusage["active_stack_phys_footprint_mib"] as? Double)
            ?? (rusage["mux_plus_backend_footprint_mib"] as? Double)
            ?? rawBackendFootprint
        let rawSavings = (obj["savings_vs_live_4x_duplicate_xcodebuildmcp_mib"] as? Double) ?? 161.0
        let backendFootprint = clampMetric(rawBackendFootprint, max: HostBudgetContract.maxMemoryMiB)
        let muxFootprint = clampMetric(rawMuxFootprint, max: HostBudgetContract.maxMemoryMiB)
        let reportedSavings = clampMetric(rawSavings, max: HostBudgetContract.maxMemoryMiB)
        let hibernated = ((obj["mux_stats"] as? [String: Any])?["backend_hibernated"] as? Bool) ?? false
        let state: HostBudgetMCPBackendState = hibernated ? .hibernated : .active
        return HostBudgetMCPPool(
            totalBackends: 1,
            activeBackends: hibernated ? 0 : 1,
            hibernatedBackends: hibernated ? 1 : 0,
            pinnedBrowserBackends: 0,
            openBrowserPages: 0,
            poolFootprintMiB: hibernated ? 0 : muxFootprint,
            savedMiB: hibernated ? max(161.0, reportedSavings) : 0,
            backends: [
                HostBudgetMCPBackend(
                    name: "xcodebuildmcp",
                    kind: "replayable",
                    state: state,
                    physFootprintMiB: hibernated ? 0 : backendFootprint,
                    openBrowserPages: 0
                )
            ]
        )
    }
}
