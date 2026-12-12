import Foundation

/// Display rules for Antigravity (`Vendor.gemini`) quota windows on the Mac panel.
/// Keeps `Fetch.gemini()` raw window labels intact for `--probe` and companion export,
/// while hiding the redundant `"Gemini Models"` subtitle unless non-Gemini (`Claude` / `GPT`)
/// or multiple distinct model groups are active.
public enum AntigravityWindowDisplay {
    /// Returns true when Antigravity windows should display explicit model-group names
    /// (e.g. a non-Gemini tracker such as `"Claude Models"` or `"GPT Models"` has spawned,
    /// or more than one distinct model group is present).
    public static func showsModelGroups(labels: [String]) -> Bool {
        let trimmed = labels
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !trimmed.isEmpty else { return false }
        let distinct = Set(trimmed.map { $0.lowercased() })
        let hasNonGemini = trimmed.contains { !$0.localizedCaseInsensitiveContains("gemini") }
        return hasNonGemini || distinct.count > 1
    }

    /// Title for an Antigravity window row. When only the single default Gemini group is active,
    /// shows `"Week"` or `"5-hour"` cleanly without repeating `"Gemini Models"`.
    public static func rowTitle(label: String, short: String, showGroups: Bool) -> String {
        if showGroups { return label }
        return short == "5h" ? "5-hour" : "Week"
    }
}
