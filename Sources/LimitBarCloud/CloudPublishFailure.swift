import CloudKit
import Foundation

public enum CloudPublishStage: String, Sendable {
    case ensureZone = "ensure-zone"
    case fetchRecord = "fetch-record"
    case encodeRecord = "encode-record"
    case saveRecord = "save-record"
}

/// Logs fixed stage names and numeric CloudKit codes only. Never logs userInfo, item keys,
/// record/zone names, quota values, localized errors, or server-supplied text.
public struct CloudPublishFailure: Error, CustomStringConvertible {
    public let stage: CloudPublishStage
    let underlying: Error

    init(stage: CloudPublishStage, underlying: Error) {
        self.stage = stage
        self.underlying = underlying
    }

    public var description: String {
        let root = underlying as NSError
        var work = [root], codes: Set<Int> = []
        var explored = 0
        while !work.isEmpty, explored < 8 {
            let next = work.removeLast()
            explored += 1
            if next.domain == CKErrorDomain { codes.insert(next.code) }
            if let cause = next.userInfo[NSUnderlyingErrorKey] as? NSError { work.append(cause) }
            if let children = next.userInfo[CKPartialErrorsByItemIDKey] as? NSDictionary {
                for case let child as NSError in children.objectEnumerator().prefix(max(0, 8 - explored - work.count)) {
                    work.append(child)
                }
            }
        }
        let codeList = codes.sorted().map(String.init).joined(separator: ",")
        return "stage=\(stage.rawValue) ck=\(codeList.isEmpty ? "none" : codeList)"
    }

    enum MissingResponse: Error { case expectedItem }

    /// Both CloudKit modify APIs can succeed at the transport level but fail a specific item.
    static func requireResult<Key: Hashable, Value>(
        _ results: [Key: Result<Value, Error>], for key: Key
    ) throws {
        guard let result = results[key] else { throw MissingResponse.expectedItem }
        _ = try result.get()
    }
}
