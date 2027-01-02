import Foundation

/// Conservative, deterministic canonicalizer for model names and slugs across independent benchmark sources.
///
/// Design invariants:
/// 1. Distinct reasoning efforts (`low`, `medium`, `high`, `xhigh`, `max`) NEVER collapse into one ID.
/// 2. `Persistent` is modeled as a distinct `ModelExecutionMode.persistent` (with `reasoningEffort = nil`)
///    and NEVER leaks into `medium` or any linear reasoning effort filter.
/// 3. Noise qualifiers such as `Default Fallback` are preserved in `provenanceQualifiers` rather than
///    splitting a family or polluting primary labels.
/// 4. Unspecified effort (`reasoningEffort == nil, executionMode == .standard`) stays distinct from explicit efforts
///    so scores are never silently inferred across variants.
public enum ModelVariantAliasResolver {

    public struct Resolution: Equatable, Sendable {
        public let identity: ModelVariantIdentity
        public let isFamilyLevelOnly: Bool
    }

    private static let providerDisplayNames: [String: String] = [
        "anthropic": "Anthropic",
        "openai": "OpenAI",
        "google": "Google",
        "xai": "xAI",
        "deepseek": "DeepSeek",
        "qwen": "Qwen",
        "moonshot": "Moonshot AI",
        "mistral": "Mistral",
        "meta": "Meta",
        "zai": "Z.AI",
        "minimax": "MiniMax",
        "nvidia": "NVIDIA",
        "cohere": "Cohere",
        "microsoft": "Microsoft",
    ]

    private static let knownCurrentConsumerFamilies: Set<String> = [
        "anthropic-claude-opus-5-6",
        "anthropic-claude-sonnet-5-6",
        "anthropic-claude-opus-5-5",
        "anthropic-claude-sonnet-5-5",
        "anthropic-claude-haiku-5-5",
        "anthropic-claude-fable-5-2",
        "openai-gpt-6-3-astra",
        "openai-gpt-6-2-sol",
        "openai-gpt-6-2-astra",
        "openai-gpt-6-1-sol",
        "openai-gpt-6-1-terra",
        "openai-gpt-6-luna",
        "google-gemini-4-carbon",
        "google-gemini-4-neon",
        "google-gemini-4-hydrogen",
        "google-gemini-4-argon",
        "google-gemini-helium",
        "xai-grok-4-7",
        "xai-grok-4-6",
        "deepseek-deepseek-v4-1-flash",
        "qwen-qwen4-max",
        "moonshot-kimi-k3-2-flash",
        "mistral-mistral-5-flash",
    ]

    private static let knownOlderFamilies: Set<String> = [
        "anthropic-claude-opus-4-5",
        "anthropic-claude-opus-4-6",
        "anthropic-claude-opus-4-7",
        "anthropic-claude-opus-4-8",
        "openai-gpt-5",
        "openai-gpt-5-mini",
        "openai-gpt-5-5",
        "google-gemini-3-5-flash",
        "google-gemini-3-8-flash",
        "xai-grok-4-20",
        "xai-grok-4-3",
        "xai-grok-4-5",
        "qwen-qwen3-6-max",
        "qwen-qwen3-7-max",
        "moonshot-kimi-k2-6",
    ]

    private static let knownFamilyTitles: [String: String] = [
        "anthropic-claude-opus-5-6": "Claude Opus 5.6",
        "anthropic-claude-sonnet-5-6": "Claude Sonnet 5.6",
        "anthropic-claude-opus-5-5": "Claude Opus 5.5",
        "anthropic-claude-sonnet-5-5": "Claude Sonnet 5.5",
        "anthropic-claude-haiku-5-5": "Claude Haiku 5.5",
        "anthropic-claude-fable-5-2": "Claude Fable 5.2",
        "anthropic-claude-fable-5-1": "Claude Fable 5.1",
        "anthropic-claude-opus-4-5": "Claude Opus 4.5",
        "anthropic-claude-opus-4-6": "Claude Opus 4.6",
        "anthropic-claude-opus-4-7": "Claude Opus 4.7",
        "openai-gpt-6-3-astra": "GPT-6.3 Astra",
        "openai-gpt-6-2-sol": "GPT-6.2 Sol",
        "openai-gpt-6-2-astra": "GPT-6.2 Astra",
        "openai-gpt-6-1-sol": "GPT-6.1 Sol",
        "openai-gpt-6-1-terra": "GPT-6.1 Terra",
        "openai-gpt-6-luna": "GPT-6 Luna",
        "openai-gpt-6-sol": "GPT-6 Sol",
        "openai-gpt-6-astra": "GPT-6 Astra",
        "google-gemini-4-carbon": "Gemini 4 Carbon",
        "google-gemini-4-neon": "Gemini 4 Neon",
        "google-gemini-4-hydrogen": "Gemini 4 Hydrogen",
        "google-gemini-4-argon": "Gemini 4 Argon",
        "google-gemini-helium": "Gemini Helium",
        "xai-grok-4-7": "Grok 4.7",
        "xai-grok-4-6": "Grok 4.6",
        "deepseek-deepseek-v4-1-flash": "DeepSeek V4.1 Flash",
        "qwen-qwen4-max": "Qwen4 Max",
        "moonshot-kimi-k3-2-flash": "Kimi K3.2 Flash",
        "mistral-mistral-5-flash": "Mistral 5 Flash",
        "meta-muse-wonder": "Muse Wonder",
        "meta-muse-ember-1-1": "Muse Ember 1.1",
        "meta-muse-glimmer-1-5": "Muse Glimmer 1.5",
    ]

    public static func resolve(
        rawName: String,
        organizationHint: String? = nil,
        sourceID: BenchmarkSourceID,
        explicitAvailability: ModelAvailabilityStatus? = nil,
        isFamilyLevelMetadata: Bool = false
    ) -> Resolution {
        let original = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        var working = original

        // 1. Strip OpenRouter-style provider prefix ("anthropic/claude-opus-5.6" or "Anthropic: Claude Opus 5.6")
        var inferredProviderFromPrefix: String? = nil
        if working.hasPrefix("~") {
            working = String(working.dropFirst())
        }
        if let slashIdx = working.firstIndex(of: "/"), !working.contains(" ") {
            inferredProviderFromPrefix = String(working[..<slashIdx])
            working = String(working[working.index(after: slashIdx)...])
        } else if let colonRange = working.range(of: ": ") {
            let prefix = String(working[..<colonRange.lowerBound])
            if normalizeProviderKey(prefix, modelHint: working) != "unknown" {
                inferredProviderFromPrefix = prefix
                working = String(working[colonRange.upperBound...])
            }
        }

        // Strip trailing OpenRouter pricing qualifiers like ":batch" or ":free" into qualifiers
        var qualifiers: [String] = []
        if let colonIdx = working.lastIndex(of: ":"), !working.contains(" ") {
            let tag = String(working[working.index(after: colonIdx)...]).trimmingCharacters(in: .whitespaces)
            if !tag.isEmpty {
                qualifiers.append(tag)
                working = String(working[..<colonIdx])
            }
        }

        // 2. Parse trailing parenthetical qualifiers: e.g. "(Max, Default Fallback)", "(Persistent)", "(xHigh)", "(Medium)"
        var effort: CanonicalReasoningTier? = nil
        var executionMode: ModelExecutionMode = .standard

        if let open = working.lastIndex(of: "("), working.hasSuffix(")"), open < working.index(before: working.endIndex) {
            let inside = String(working[working.index(after: open)..<working.index(before: working.endIndex)])
            let base = String(working[..<open]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !base.isEmpty {
                let parts = inside.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                var matchedAny = false
                for part in parts {
                    let lower = part.lowercased()
                    if lower == "default fallback" || lower == "fallback" || lower == "batch" {
                        qualifiers.append(part)
                        matchedAny = true
                    } else if lower == "persistent" || lower == "persistent mode" {
                        executionMode = .persistent
                        effort = nil
                        matchedAny = true
                    } else if lower == "adaptive" || lower == "adaptive thinking" {
                        executionMode = .adaptive
                        matchedAny = true
                    } else if let parsedEffort = parseEffortToken(lower) {
                        if executionMode != .persistent {
                            effort = parsedEffort
                        }
                        matchedAny = true
                    } else {
                        qualifiers.append(part)
                    }
                }
                if matchedAny {
                    working = base
                }
            }
        }

        // 3. Parse Epoch/LiveBench underscore or hyphen effort suffixes:
        // e.g. "claude-opus-5-6_max", "gemini-helium_xhigh", "gpt-6.2-sol-medium-effort", "gpt-6.3-astra_persistent"
        if effort == nil && executionMode == .standard {
            let extracted = extractSuffixQualifier(from: working)
            working = extracted.base
            if let mode = extracted.executionMode {
                executionMode = mode
            }
            if let tier = extracted.effort, executionMode != .persistent {
                effort = tier
            }
            qualifiers.append(contentsOf: extracted.qualifiers)
        }

        // 4. Strip trailing snapshot date stamps on slugs (e.g. "-1017", "-1214", "-20251101", "-0731", "-0423")
        // into qualifiers so cross-source family matching stays accurate while preserving raw aliases.
        let dateStripped = stripTrailingDateStamp(from: working)
        if let stamp = dateStripped.stamp {
            qualifiers.append("snapshot:\(stamp)")
            working = dateStripped.base
        }

        // 5. Normalize provider key & display name
        let providerKey = normalizeProviderKey(
            organizationHint ?? inferredProviderFromPrefix ?? "",
            modelHint: working
        )
        let providerDisplay = providerDisplayNames[providerKey]
            ?? (organizationHint?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                ? organizationHint!.trimmingCharacters(in: .whitespacesAndNewlines)
                : providerKey.capitalized)

        // 6. Build normalized family slug & clean human title
        let modelSlug = normalizeFamilyModelSlug(working, providerKey: providerKey)
        let familyKey = "\(providerKey)-\(modelSlug)"
        let familyTitle = knownFamilyTitles[familyKey] ?? prettyTitle(from: working)

        // 7. Determine explicit availability (never guessed solely from date)
        let availability: ModelAvailabilityStatus = {
            if let explicitAvailability { return explicitAvailability }
            let lower = original.lowercased()
            if lower.contains("preview") || lower.contains("pre-release") || lower.contains("-exp") || lower.contains("experimental") {
                return .previewOrExperimental
            }
            if knownCurrentConsumerFamilies.contains(familyKey) {
                return .currentConsumer
            }
            if knownOlderFamilies.contains(familyKey) {
                return .olderOrRetired
            }
            return .unknown
        }()

        // 8. Canonical variant ID: strict separation of effort and execution mode
        let variantSuffix: String = {
            if executionMode == .persistent { return "@mode:persistent" }
            if executionMode == .adaptive, let effort { return "@adaptive-\(effort.rawValue)" }
            if executionMode == .adaptive { return "@mode:adaptive" }
            if let effort { return "@\(effort.rawValue)" }
            return "@unspecified"
        }()

        let canonicalID = "\(providerKey)/\(modelSlug)\(variantSuffix)"
        var uniqueQualifiers: [String] = []
        for q in qualifiers where !uniqueQualifiers.contains(q) {
            uniqueQualifiers.append(q)
        }
        let identity = ModelVariantIdentity(
            canonicalID: canonicalID,
            providerKey: providerKey,
            providerDisplayName: providerDisplay,
            familyKey: familyKey,
            familyTitle: familyTitle,
            reasoningEffort: executionMode == .persistent ? nil : effort,
            executionMode: executionMode,
            provenanceQualifiers: uniqueQualifiers,
            availability: availability,
            rawSourceAliases: [sourceID: [original]]
        )
        return Resolution(identity: identity, isFamilyLevelOnly: isFamilyLevelMetadata)
    }

    public static func normalizeProviderKey(_ hint: String, modelHint: String) -> String {
        let combined = "\(hint) \(modelHint)".lowercased()
        if combined.contains("anthropic") || combined.contains("claude") { return "anthropic" }
        if combined.contains("openai") || combined.contains("gpt-") || combined.contains("gpt ") || combined.hasPrefix("o3") || combined.hasPrefix("o4") { return "openai" }
        if combined.contains("google") || combined.contains("deepmind") || combined.contains("gemini") || combined.contains("gemma") { return "google" }
        if combined.contains("xai") || combined.contains("x.ai") || combined.contains("x-ai") || combined.contains("spacexsi") || combined.contains("grok") { return "xai" }
        if combined.contains("deepseek") { return "deepseek" }
        if combined.contains("alibaba") || combined.contains("qwen") { return "qwen" }
        if combined.contains("moonshot") || combined.contains("kimi") { return "moonshot" }
        if combined.contains("mistral") { return "mistral" }
        if combined.contains("meta") || combined.contains("llama") || combined.contains("muse-") || combined.contains("muse ") { return "meta" }
        if combined.contains("z.ai") || combined.contains("zhipu") || combined.contains("glm") { return "zai" }
        if combined.contains("minimax") { return "minimax" }
        if combined.contains("nvidia") || combined.contains("nemotron") { return "nvidia" }
        if combined.contains("cohere") { return "cohere" }
        if combined.contains("microsoft") { return "microsoft" }
        let cleaned = hint.lowercased().split { !($0.isLetter || $0.isNumber) }.joined(separator: "-")
        return cleaned.isEmpty ? "unknown" : cleaned
    }

    public static func parseEffortToken(_ token: String) -> CanonicalReasoningTier? {
        let cleaned = token
            .replacingOccurrences(of: " effort", with: "")
            .replacingOccurrences(of: "-effort", with: "")
            .replacingOccurrences(of: " thinking", with: "")
            .replacingOccurrences(of: " reasoning", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        switch cleaned {
        case "non-reasoning", "no reasoning", "no thinking", "minimal", "standard", "none":
            return .standard
        case "low", "light":
            return .low
        case "medium", "med":
            return .medium
        case "high", "thinking", "reasoning":
            return .high
        case "xhigh", "extra high", "extra-high", "x-high":
            return .xhigh
        case "max", "ultra":
            return .max
        default:
            return nil
        }
    }

    private static func extractSuffixQualifier(from raw: String) -> (
        base: String,
        effort: CanonicalReasoningTier?,
        executionMode: ModelExecutionMode?,
        qualifiers: [String]
    ) {
        var base = raw
        var qualifiers: [String] = []
        let lower = raw.lowercased()

        // Check underscore suffix (Epoch style: `claude-opus-5-6_max`, `gpt-6.3-astra_persistent`, `gpt-5.5_unknown`)
        if let idx = base.lastIndex(of: "_") {
            let suffix = String(base[base.index(after: idx)...]).lowercased()
            let stem = String(base[..<idx])
            if !stem.isEmpty {
                if suffix == "persistent" {
                    return (stem, nil, .persistent, qualifiers)
                }
                if suffix == "adaptive" {
                    return (stem, nil, .adaptive, qualifiers)
                }
                if suffix == "unknown" {
                    qualifiers.append("effort:unknown")
                    return (stem, nil, nil, qualifiers)
                }
                if let tier = parseEffortToken(suffix) {
                    return (stem, tier, nil, qualifiers)
                }
            }
        }

        // Check hyphenated effort suffixes (LiveBench / slug style)
        let hyphenPatterns: [(suffix: String, tier: CanonicalReasoningTier?, mode: ModelExecutionMode?)] = [
            ("-persistent", nil, .persistent),
            ("-xhigh-effort", .xhigh, nil),
            ("-extra-high-effort", .xhigh, nil),
            ("-high-effort", .high, nil),
            ("-medium-effort", .medium, nil),
            ("-low-effort", .low, nil),
            ("-max-effort", .max, nil),
            ("-non-reasoning", .standard, nil),
            ("-minimal", .standard, nil),
            ("-xhigh", .xhigh, nil),
            ("-medium", .medium, nil),
            ("-high", .high, nil),
            ("-low", .low, nil),
            ("-max", .max, nil),
        ]
        // Guard: do NOT strip "-max" when "max" is the model name itself (e.g. "qwen4-max", "qwen3.7-max")
        let maxIsModelName = lower.contains("qwen") || lower.contains("minimax")
        for pat in hyphenPatterns {
            if pat.suffix == "-max" && maxIsModelName { continue }
            if lower.hasSuffix(pat.suffix) && base.count > pat.suffix.count {
                base = String(base.dropLast(pat.suffix.count))
                // Also strip optional "-thinking-64k" / "-thinking" left immediately before effort
                if let thinkRange = base.range(of: #"-thinking(-\d+k)?$"#, options: [.regularExpression, .caseInsensitive]) {
                    qualifiers.append(String(base[thinkRange]).trimmingCharacters(in: CharacterSet(charactersIn: "-")))
                    base = String(base[..<thinkRange.lowerBound])
                }
                return (base, pat.tier, pat.mode, qualifiers)
            }
        }

        return (raw, nil, nil, qualifiers)
    }

    private static func stripTrailingDateStamp(from raw: String) -> (base: String, stamp: String?) {
        // Matches -YYYYMMDD, -YYYY-MM-DD, or -MMDD (4 digits at end of slug like deepseek-v4.1-flash-1214)
        let patterns = [
            #"-(\d{4}-\d{2}-\d{2})$"#,
            #"-(\d{8})$"#,
            #"-((?:0[1-9]|1[0-2])(?:0[1-9]|[12]\d|3[01]))$"#,
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern),
               let match = regex.firstMatch(in: raw, range: NSRange(raw.startIndex..., in: raw)),
               let fullRange = Range(match.range(at: 0), in: raw),
               let stampRange = Range(match.range(at: 1), in: raw) {
                let stem = String(raw[..<fullRange.lowerBound])
                if !stem.isEmpty {
                    return (stem, String(raw[stampRange]))
                }
            }
        }
        return (raw, nil)
    }

    private static func normalizeFamilyModelSlug(_ raw: String, providerKey: String) -> String {
        // Normalize dots/spaces/underscores to hyphens so "claude-opus-5.6", "Claude Opus 5.6", and "claude-opus-5-6"
        // all map to the exact same family slug "claude-opus-5-6".
        var tokens = raw.lowercased()
            .replacingOccurrences(of: ".", with: "-")
            .split { !($0.isLetter || $0.isNumber) }
            .map(String.init)
        // Normalize "claude-5-opus" -> "claude-opus-5"
        if tokens.count >= 3 && tokens[0] == "claude",
           Double(tokens[1]) != nil,
           ["opus", "sonnet", "haiku", "fable"].contains(tokens[2]) {
            tokens.swapAt(1, 2)
        }
        // Normalize "mistral-5-0-flash" -> "mistral-5-flash" when minor is explicit 0 only if needed
        if tokens.first == "gpt", tokens.count >= 2, tokens[1].hasPrefix("6") || tokens[1].hasPrefix("5") {
            // keep exact major-minor digits
        }
        return tokens.joined(separator: "-")
    }

    private static func prettyTitle(from raw: String) -> String {
        // If already has spaces and mixed case, clean lightly
        if raw.contains(" ") {
            return raw.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let parts = raw.split(separator: "-").map(String.init)
        var out: [String] = []
        var i = 0
        while i < parts.count {
            let p = parts[i]
            let lower = p.lowercased()
            // Re-join numeric version pairs like ["5", "6"] -> "5.6"
            if i + 1 < parts.count,
               p.allSatisfy(\.isNumber), parts[i + 1].allSatisfy(\.isNumber),
               p.count <= 2, parts[i + 1].count <= 2 {
                out.append("\(p).\(parts[i + 1])")
                i += 2
                continue
            }
            switch lower {
            case "gpt": out.append("GPT")
            case "glm": out.append("GLM")
            case "ai": out.append("AI")
            case "vl": out.append("VL")
            case "deepseek": out.append("DeepSeek")
            case "minimax": out.append("MiniMax")
            case "openai": out.append("OpenAI")
            default:
                if lower.hasPrefix("v"), lower.dropFirst().first?.isNumber == true {
                    out.append("V" + lower.dropFirst())
                } else {
                    out.append(p.prefix(1).uppercased() + p.dropFirst())
                }
            }
            i += 1
        }
        // Keep "GPT-6.2" hyphenated nicely
        var joined = out.joined(separator: " ")
        joined = joined.replacingOccurrences(of: "GPT ", with: "GPT-")
        return joined
    }
}
