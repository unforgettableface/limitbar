import CloudKit
import Foundation
import LimitBarKit

/// How an envelope is stored in the user's CloudKit PRIVATE database: one record per publishing Mac in a custom
/// zone, overwritten in place. The payload is the contract's own JSON, so CloudKit never needs a schema change
/// when the contract gains optional fields. Only the user's own Apple ID can read it; the developer cannot.
public enum CloudQuotaRecord {
    public static let zoneName = "LimitBarQuota"
    public static let recordType = "QuotaEnvelope"
    public static let subscriptionID = "limitbar-quota-db"
    public static var zoneID: CKRecordZone.ID { CKRecordZone.ID(zoneName: zoneName, ownerName: CKCurrentUserDefaultName) }

    enum Field {
        static let payload = "payload", schemaVersion = "schemaVersion", generatedAt = "generatedAt",
                   sourceID = "sourceID", sourceName = "sourceName", origin = "origin"
    }

    public static func recordID(sourceID: String) -> CKRecord.ID {
        CKRecord.ID(recordName: "mac-\(sourceID)", zoneID: zoneID)
    }

    /// Writes the envelope into `record` (a fresh record, or the server's copy to keep its change tag).
    public static func fill(_ record: CKRecord, with e: QuotaEnvelope) throws {
        record[Field.payload] = try QuotaCodec.encode(e) as NSData
        record[Field.schemaVersion] = e.version as NSNumber
        record[Field.generatedAt] = e.generatedAt as NSDate
        record[Field.sourceID] = e.source.id as NSString
        record[Field.sourceName] = e.source.name as NSString
        record[Field.origin] = e.origin.rawValue as NSString
    }

    public static func makeRecord(_ e: QuotaEnvelope) throws -> CKRecord {
        let r = CKRecord(recordType: recordType, recordID: recordID(sourceID: e.source.id))
        try fill(r, with: e)
        return r
    }

    public static func envelope(from record: CKRecord) throws -> QuotaEnvelope {
        guard record.recordType == recordType, let data = record[Field.payload] as? Data else {
            throw QuotaCodecError.malformed
        }
        return try QuotaCodec.decode(data)
    }
}
