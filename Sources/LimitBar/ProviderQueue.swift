import Foundation
import LimitBarKit

/// The Limits queue and its menu-bar subset use the same provider identities, readings, and ranks.
struct ProviderQueue {
    let installed: [Vendor]
    let snapshots: [Vendor: Snapshot]
    let duetActive: Bool

    var vendors: [Vendor] {
        var seen = Set<Vendor>()
        return installed.map { $0 == .duet ? .claude : $0 }.filter { seen.insert($0).inserted }
    }

    func snapshot(for vendor: Vendor) -> Snapshot? {
        guard vendor == .claude else { return snapshots[vendor] }
        return mergedClaudeSnapshot(claude: snapshots[.claude], duet: snapshots[.duet], duetActive: duetActive)
    }

    func quota(for vendor: Vendor) -> ProviderQuota {
        snapshot(for: vendor).map(CompanionExport.provider)
            ?? ProviderQuota(id: ProviderID(vendor.rawValue), name: vendor.name,
                             kind: vendor.kind == .web ? .web : .cli, status: .unknown)
    }

    func orderedVendors(sort: ProviderSort, now: Date) -> [Vendor] {
        sort.apply(to: vendors, now: now, quota: quota)
    }

    func menuBarVendors(in orderedVendors: [Vendor], includes: (Vendor) -> Bool) -> [Vendor] {
        // Keep existing menu-bar visibility, including when only the Duet card source is installed.
        let installedVendors = Set(installed)
        return orderedVendors.filter { installedVendors.contains($0) && includes($0) }
    }
}
