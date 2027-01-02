import Foundation
import LimitBarKit

/// The Limits queue and its menu-bar subset use the same provider identities, readings, and ranks.
struct ProviderQueue {
    let installed: [Vendor]
    let barCandidates: [Vendor]?
    let snapshots: [Vendor: Snapshot]
    let duetActive: Bool

    init(installed: [Vendor], snapshots: [Vendor: Snapshot], duetActive: Bool, barCandidates: [Vendor]? = nil) {
        self.installed = installed
        self.barCandidates = barCandidates
        self.snapshots = snapshots
        self.duetActive = duetActive
    }

    var vendors: [Vendor] {
        var seen = Set<Vendor>()
        return installed.map { $0 == .duet ? .claude : $0 }.filter { seen.insert($0).inserted }
    }

    func snapshot(for vendor: Vendor) -> Snapshot? {
        guard vendor == .claude else { return snapshots[vendor] }
        return mergedClaudeSnapshot(claude: snapshots[.claude], duet: snapshots[.duet], duetActive: duetActive)
    }

    func quota(for vendor: Vendor) -> ProviderQuota {
        if vendor.kind == .accountFree {
            return CompanionExport.provider(snapshot(for: vendor) ?? .accountFreeUnavailable(vendor))
        }
        return snapshot(for: vendor).map(CompanionExport.provider)
            ?? ProviderQuota(id: ProviderID(vendor.rawValue), name: vendor.name,
                             kind: vendor.kind == .web ? .web : .cli, status: .unknown)
    }

    func orderedVendors(sort: ProviderSort, now: Date) -> [Vendor] {
        sort.apply(to: vendors, now: now, quota: quota)
    }

    /// Projects the queue into visible menu-bar providers through the same single `ProviderSort` rank.
    /// Preserves multi-account shared-pool bar representatives (`barCandidates`) when present.
    func menuBarVendors(in orderedVendors: [Vendor], sort: ProviderSort? = nil, now: Date = Date(),
                        includes: (Vendor) -> Bool) -> [Vendor] {
        if let barCandidates {
            let visible = barCandidates.filter { $0 != .duet && includes($0) }
            if let sort {
                return sort.apply(to: visible, now: now, quota: quota)
            }
            let allowed = Set(visible)
            return orderedVendors.filter { allowed.contains($0) }
        }
        // Keep existing menu-bar visibility, including when only the Duet card source is installed.
        let installedVendors = Set(installed)
        return orderedVendors.filter { installedVendors.contains($0) && includes($0) }
    }
}
