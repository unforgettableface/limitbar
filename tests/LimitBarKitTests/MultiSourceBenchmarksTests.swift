import Compression
import Foundation
import Testing
@testable import LimitBarKit

/// Focused acceptance cases for Roomies' independent multi-source Model Intelligence dashboard:
/// missing data, alias & effort/Persistent separation, versioned incremental refresh, attribution &
/// row-level provenance (including Artificial Analysis public-mode gating), chart state, and account preservation.
struct MultiSourceBenchmarksTests {

    // MARK: - 1. Missing Data & Incompatible Units (Never Zero, Never Silently Averaged)

    @Test func liveBenchPreservesBlankCellsAndOmitsPartialOverall() throws {
        let csv = """
        model,long_agentic,reasoning,coding,browser,data_analysis,research,design
        claude-opus-5.6,80.0,92.1,88.5,97.4,84.9,93.4,83.8
        grok-4.7-preview,45.3,82.7,,49.3,76.9,89.5,75.4
        ergo-1.0,43.9,87.7,65.6,0.0,79.1,81.7,72.9
        """
        let adapter = LiveBenchAdapter(preferredReleaseID: "20261216")
        let ingest = try adapter.parse(
            releaseID: "20261216",
            tableCSV: csv,
            categoriesJSON: PermittedBenchmarkFixtures.liveBench20261216CategoriesJSON,
            fetchedAt: Date(timeIntervalSince1970: 1_800_000_000)
        )
        let snapshot = BenchmarkRegistryEngine.buildSnapshot(from: [ingest])

        let opus = try #require(snapshot.models.first { $0.identity.familyKey == "anthropic-claude-opus-5-6" })
        #expect(opus.value(for: "livebench:coding") == 88.5)
        #expect(opus.value(for: "livebench:overall") != nil)

        // Blank cell MUST remain nil (never 0) and MUST cause livebench:overall to stay nil (never average partial suites)
        let grok = try #require(snapshot.models.first { $0.identity.familyKey == "xai-grok-4-7-preview" })
        #expect(grok.value(for: "livebench:coding") == nil)
        #expect(grok.value(for: "livebench:overall") == nil)
        #expect(grok.observation(for: "livebench:overall")?.notes?.contains("omitted") == true)

        // Genuine published 0.0 remains 0.0 (distinct from nil)
        let ergo = try #require(snapshot.models.first { $0.identity.rawSourceAliases[.liveBench]?.contains("ergo-1.0") == true })
        #expect(ergo.value(for: "livebench:browser") == 0.0)
        #expect(ergo.value(for: "livebench:overall") != nil)
    }

    @Test func radarRejectsIncompatibleUnitsAndAbsentAxes() throws {
        let snapshot = PermittedBenchmarkFixtures.buildPublicSnapshot()

        // Arena uses Bradley-Terry ratings (unbounded) — MUST NOT plot on a 0...100 radar polygon
        let arenaModels = snapshot.models.filter { $0.value(for: "arena:text_style_control") != nil }
        let arenaRadar = MultiSourceDashboardProjection.radarProjection(
            snapshot: snapshot,
            models: Array(arenaModels.prefix(2)),
            sourceID: .arena
        )
        #expect(!arenaRadar.canPlot)
        #expect(arenaRadar.unavailableReason != nil)
        #expect(!BenchmarkUnit.bradleyTerryRating.isCompatibleForRadar(with: .points0To100))
        #expect(!BenchmarkUnit.bradleyTerryRating.isCompatibleForSameAxis(with: .points0To100))

        // LiveBench 2.0 has 7 same-scale (0...100 pts) suites — valid radar for measured models
        let lbModels = snapshot.models.filter { $0.value(for: "livebench:long_agentic") != nil }
        let lbRadar = MultiSourceDashboardProjection.radarProjection(
            snapshot: snapshot,
            models: Array(lbModels.prefix(3)),
            sourceID: .liveBench
        )
        #expect(lbRadar.canPlot)
        #expect(lbRadar.axes.count == 7)
        #expect(lbRadar.unit == .points0To100)

        // Including a model missing LiveBench scores MUST shrink shared axes to 0 (never plot missing as zero)
        let astraMax = try #require(snapshot.models.first { $0.id == "openai/gpt-6-3-astra@max" })
        let mixedRadar = MultiSourceDashboardProjection.radarProjection(
            snapshot: snapshot,
            models: [lbModels[0], astraMax],
            sourceID: .liveBench
        )
        #expect(!mixedRadar.canPlot)
        #expect(mixedRadar.axes.isEmpty)
    }

    // MARK: - 2. Aliases, Variant Separation & Persistent Execution Mode (V36 Clip 2 & 3)

    @Test func aliasResolutionPreservesExactVariantsAndSeparatesPersistentFromMedium() throws {
        // Cross-source identical variant aligns cleanly while keeping raw aliases verbatim
        let arenaOpusMax = ModelVariantAliasResolver.resolve(
            rawName: "Claude Opus 5.6 (Max)",
            organizationHint: "anthropic",
            sourceID: .arena
        ).identity
        let epochOpusMax = ModelVariantAliasResolver.resolve(
            rawName: "claude-opus-5-6_max",
            organizationHint: "Anthropic",
            sourceID: .epochAI
        ).identity
        let fallbackOpusMax = ModelVariantAliasResolver.resolve(
            rawName: "Claude Opus 5.6 (Max, Default Fallback)",
            organizationHint: "Anthropic",
            sourceID: .artificialAnalysis
        ).identity

        #expect(arenaOpusMax.canonicalID == "anthropic/claude-opus-5-6@max")
        #expect(epochOpusMax.canonicalID == arenaOpusMax.canonicalID)
        #expect(fallbackOpusMax.canonicalID == arenaOpusMax.canonicalID)
        #expect(fallbackOpusMax.provenanceQualifiers.contains("Default Fallback"))
        #expect(!fallbackOpusMax.displayTitle.contains("Default Fallback"))

        // Distinct effort tiers NEVER collapse into each other
        let solLow = ModelVariantAliasResolver.resolve(rawName: "GPT-6.2 Sol (Low)", organizationHint: "openai", sourceID: .arena).identity
        let solMed = ModelVariantAliasResolver.resolve(rawName: "GPT-6.2 Sol (Medium)", organizationHint: "openai", sourceID: .arena).identity
        let solUnspec = ModelVariantAliasResolver.resolve(rawName: "gpt-6.2-sol", sourceID: .liveBench).identity
        #expect(Set([solLow.canonicalID, solMed.canonicalID, solUnspec.canonicalID]).count == 3)
        #expect(Set([solLow.familyKey, solMed.familyKey, solUnspec.familyKey]).count == 1)

        // Persistent is a distinct execution mode (NOT Medium) and MUST NOT leak into a Medium-only filter
        let astraPersistent = ModelVariantAliasResolver.resolve(
            rawName: "GPT-6.3 Astra (Persistent)",
            organizationHint: "openai",
            sourceID: .arena
        ).identity
        #expect(astraPersistent.executionMode == .persistent)
        #expect(astraPersistent.reasoningEffort == nil)
        #expect(astraPersistent.canonicalID == "openai/gpt-6-3-astra@mode:persistent")

        let snapshot = PermittedBenchmarkFixtures.buildPublicSnapshot()
        let mediumOnly = MultiSourceHierarchyBuilder.filterVariants(
            snapshot.models,
            allowedEfforts: [.medium],
            includePersistent: false,
            includeUnspecifiedEffort: false
        )
        #expect(!mediumOnly.isEmpty)
        #expect(mediumOnly.allSatisfy { $0.identity.reasoningEffort == .medium && $0.identity.executionMode != .persistent })

        let mediumPlusPersistent = MultiSourceHierarchyBuilder.filterVariants(
            snapshot.models,
            allowedEfforts: [.medium],
            includePersistent: true,
            includeUnspecifiedEffort: false
        )
        #expect(mediumPlusPersistent.contains { $0.identity.executionMode == .persistent })

        // OpenRouter family-level metadata attaches context/pricing without copying scores across variants
        let astraMax = try #require(snapshot.models.first { $0.id == "openai/gpt-6-3-astra@max" })
        #expect(astraMax.metadata?.contextLength == 1_050_000)
        #expect(astraMax.metadata?.matchedAtFamilyLevel == true)
        #expect(astraMax.value(for: "arena:text_style_control") != nil)
        #expect(astraMax.value(for: "livebench:long_agentic") == nil) // Unspecified LiveBench score NOT copied onto @max!
    }

    // MARK: - 3. Versioned Incremental Refresh, Stale Status & Release History

    @Test func incrementalSingleSourceRefreshPreservesOtherSourcesAndReleaseHistory() throws {
        let t1 = Date(timeIntervalSince1970: 1_795_000_000)
        let t2 = t1.addingTimeInterval(40 * 86_400) // 40 days later

        let lbOld = try LiveBenchAdapter(preferredReleaseID: "20261106").parse(
            releaseID: "20261106",
            tableCSV: PermittedBenchmarkFixtures.liveBench20261106CSV,
            fetchedAt: t1
        )
        let arena = try ArenaDatasetAdapter().parse(
            rowsByConfig: ["text_style_control": PermittedBenchmarkFixtures.arenaTextRows],
            fetchedAt: t1
        )

        let snapV1 = BenchmarkRegistryEngine.buildSnapshot(from: [lbOld, arena], generatedAt: t1)
        var history = MultiSourceSnapshotHistory()
        #expect(history.record(snapV1) == true)
        // Duplicate within 12h is skipped
        #expect(history.record(snapV1) == false)

        // Check stale detection at t2 (>48h old)
        #expect(snapV1.freshness(for: .liveBench, now: t2) == .stale)
        #expect(snapV1.freshness(for: .arena, now: t2) == .stale)
        #expect(snapV1.freshness(for: .epochAI, now: t2) == .unavailable)

        // Incrementally refresh ONLY LiveBench to 2026-12-16
        let lbNew = try LiveBenchAdapter(preferredReleaseID: "20261216").parse(
            releaseID: "20261216",
            tableCSV: PermittedBenchmarkFixtures.liveBench20261216CSV,
            categoriesJSON: PermittedBenchmarkFixtures.liveBench20261216CategoriesJSON,
            fetchedAt: t2
        )
        let snapV2 = BenchmarkRegistryEngine.merging(ingest: lbNew, into: snapV1, generatedAt: t2)
        #expect(history.record(snapV2) == true)

        // LiveBench is now fresh at 2026-12-16; Arena remains preserved verbatim at t1 (stale until refreshed)
        #expect(snapV2.sourceReleases[.liveBench]?.releaseVersion == "2026-12-16")
        #expect(snapV2.freshness(for: .liveBench, now: t2) == .fresh)
        #expect(snapV2.sourceReleases[.arena]?.releaseVersion == "2026-12-28")
        #expect(snapV2.freshness(for: .arena, now: t2) == .stale)
        #expect(snapV2.models.contains { $0.id == "anthropic/claude-opus-5-6@unspecified" })
        #expect(snapV2.models.contains { $0.id == "openai/gpt-6-3-astra@max" })

        // Release history tracks both LiveBench versions chronologically
        #expect(history.releaseHistory[.liveBench]?.map(\.releaseVersion) == ["2026-11-06", "2026-12-16"])
        #expect(history.previous(before: snapV2)?.sourceReleases[.liveBench]?.releaseVersion == "2026-11-06")
    }

    @Test func minimalZipReaderAndCSVParserHandleEpochFormat() throws {
        let csvContent = """
        Model version,mean_score,Organization,Training compute notes,stderr
        claude-opus-5-6_max,0.941,Anthropic,"Multi-line
        quoted note, with comma",0.0148
        """
        let zipData = makeStoredZip(entries: ["gpqa_diamond.csv": Data(csvContent.utf8)])
        let extracted = try MinimalZipReader.extract(from: zipData) { $0.hasSuffix(".csv") }
        let rawCSV = try #require(extracted["gpqa_diamond.csv"]).map { $0 }
        let table = StrictCSVParser.parse(String(decoding: rawCSV, as: UTF8.self))
        #expect(table.rows.count == 1)
        #expect(table.rows[0]["Model version"] == "claude-opus-5-6_max")
        #expect(table.rows[0]["Training compute notes"]?.contains("quoted note, with comma") == true)
    }

    // MARK: - 4. Attribution, Row-Level Provenance & Artificial Analysis Isolation

    @Test func publicModeEnforcesRowProvenanceAndBlocksArtificialAnalysis() throws {
        let snapshot = PermittedBenchmarkFixtures.buildPublicSnapshot()
        #expect(snapshot.isPublicSafe == true)

        // Verify CC BY 4.0 and API metadata license receipts & attributions are present
        #expect(snapshot.sourceReleases[.liveBench]?.license.licenseID == "CC-BY-4.0")
        #expect(snapshot.sourceReleases[.arena]?.license.licenseID == "CC-BY-4.0")
        #expect(snapshot.sourceReleases[.epochAI]?.license.licenseID.contains("CC-BY-4.0") == true)
        #expect(snapshot.sourceReleases[.openRouter]?.license.policy == .publicLiveMetadataOnly)
        #expect(Acknowledgements.notices.contains { $0.name.contains("LiveBench") })
        #expect(Acknowledgements.notices.contains { $0.name.contains("Arena") })
        #expect(Acknowledgements.notices.contains { $0.name.contains("Epoch AI") })
        #expect(Acknowledgements.notices.contains { $0.name.contains("OpenRouter") })

        // Epoch AI external third-party CSV rows MUST be filtered out of public snapshots
        #expect(snapshot.metrics["epoch:aider_polyglot_external"] != nil || snapshot.models.allSatisfy { $0.observation(for: "epoch:aider_polyglot_external") == nil })
        #expect(snapshot.models.allSatisfy { $0.observation(for: "epoch:aider_polyglot_external") == nil })
        // While Epoch internal CC BY 4.0 rows ARE preserved with stderr uncertainty and Inspect log link
        let astraMax = try #require(snapshot.models.first { $0.id == "openai/gpt-6-3-astra@max" })
        let gpqa = try #require(astraMax.observation(for: "epoch:gpqa_diamond"))
        #expect(gpqa.provenance.isPublicDisplayPermitted == true)
        #expect(gpqa.uncertainty?.standardError != nil)

        // Isolated Artificial Analysis connector MUST fail closed in public mode
        let aaPublic = ArtificialAnalysisIsolatedConnector(governance: .publicDefault)
        let dummyAA = AACatalog(
            models: [AAModel(id: "aa-1", name: "Claude Opus 5.6 (Max)", slug: "opus-max", model_creator: .init(id: "anthropic", name: "Anthropic"), evaluations: ["artificial_analysis_intelligence_index": 72])],
            fetchedAt: Date(),
            indexVersion: 5.1
        )
        #expect(throws: BenchmarkAdapterError.unauthorizedRestrictedSource(.artificialAnalysis)) {
            _ = try aaPublic.convert(catalog: dummyAA)
        }

        // Even if ingested under a private authorized policy, scrubbing for public mode removes every AA trace
        let privatePolicy = BenchmarkGovernancePolicy(isPublicCustomerMode: false, allowPrivateArtificialAnalysis: true)
        let aaAuthorized = ArtificialAnalysisIsolatedConnector(governance: privatePolicy)
        let aaIngest = try aaAuthorized.convert(catalog: dummyAA)
        let privateSnap = BenchmarkRegistryEngine.merging(ingest: aaIngest, into: snapshot, policy: privatePolicy)
        #expect(privateSnap.sourceReleases[.artificialAnalysis] != nil)
        #expect(privateSnap.isPublicSafe == false)

        let scrubbed = BenchmarkRegistryEngine.scrub(privateSnap, policy: .publicDefault)
        #expect(scrubbed.isPublicSafe == true)
        #expect(scrubbed.sourceReleases[.artificialAnalysis] == nil)
        #expect(scrubbed.models.allSatisfy { $0.observationsByMetricID.values.allSatisfy { $0.sourceID != .artificialAnalysis } })
    }

    // MARK: - 5. Chart State, Shared Selection & Quota Insight Separation

    @Test func chartStateSideBySideAndQuotaInsightSeparateUsageFromBenchmarks() throws {
        let snapshot = PermittedBenchmarkFixtures.buildPublicSnapshot()
        let now = Date()
        let fresh = now.addingTimeInterval(-60)
        let src = SourceDevice(id: "mac", name: "Mac")

        // Claude is low (92% used -> 8% left); OpenAI is ready (20% used -> 80% left)
        let claudeReading = ProviderReading(
            quota: ProviderQuota(
                id: .claude, name: "Claude", kind: .cli, status: .ok, plan: "Max",
                headlineWindowID: "5h",
                windows: [QuotaWindow(id: "5h", label: "5-hour", shortLabel: "5h", period: .fiveHour, usedPercent: 92, resetsAt: now.addingTimeInterval(3600))],
                balances: [SyncedUsageSummary(weekTokens: 900_000, weekCalls: 14, weekUSD: 38, todayTokens: 120_000, todayCalls: 3, todayUSD: 5).toBalance()],
                measuredAt: fresh
            ),
            source: src, generatedAt: fresh, origin: .collector
        )
        let codexReading = ProviderReading(
            quota: ProviderQuota(
                id: .codex, name: "Codex", kind: .cli, status: .ok, plan: "Pro",
                headlineWindowID: "5h",
                windows: [QuotaWindow(id: "5h", label: "5-hour", shortLabel: "5h", period: .fiveHour, usedPercent: 20, resetsAt: now.addingTimeInterval(7200))],
                measuredAt: fresh
            ),
            source: src, generatedAt: fresh, origin: .collector
        )

        var prefs = ModelIntelligencePreferences()
        prefs.multiSourceComparisonIDs = [
            "anthropic/claude-opus-5-6@unspecified",
            "openai/gpt-6-3-astra@unspecified",
            "google/gemini-4-neon@unspecified",
        ]
        prefs.chartViewports["multisource|livebench:overall|default"] = ChartViewport(
            x: ChartAxisRange(start: 0.1, span: 0.5),
            y: ChartAxisRange(start: 0.4, span: 0.6)
        )
        prefs.savedMultiSourceComparisons = [
            SavedMultiSourceComparison(
                name: "Agentic Leaders",
                modelIDs: prefs.multiSourceComparisonIDs!,
                primarySourceID: .liveBench,
                primaryMetricID: "livebench:long_agentic"
            )
        ]
        prefs.savedPreferredRosters = [
            SavedPreferredRoster(name: "Daily Trio", modelIDs: prefs.multiSourceComparisonIDs!)
        ]

        // Preferences + chart viewports + saved multi-source comparisons round-trip cleanly
        let restored = try JSONDecoder().decode(ModelIntelligencePreferences.self, from: JSONEncoder().encode(prefs))
        #expect(restored == prefs)
        #expect(restored.chartViewports["multisource|livebench:overall|default"]?.x.span == 0.5)

        // Side-by-side section projection computes per-metric winners without losing missing cells
        let models = prefs.multiSourceComparisonIDs!.compactMap { snapshot.model(id: $0) }
        let sections = MultiSourceDashboardProjection.sideBySideSections(
            snapshot: snapshot,
            models: models,
            focusedMetricIDs: ["livebench:long_agentic", "livebench:coding"]
        )
        #expect(sections.count == 2)
        #expect(sections[0].bestModelIDs == ["google/gemini-4-neon@unspecified"])
        #expect(sections[1].bestModelIDs == ["openai/gpt-6-3-astra@unspecified"])

        // Quota insight picks ready OpenAI/Google alternative when top Claude pool is constrained
        let insight = try #require(MultiSourceDashboardProjection.quotaInsight(
            snapshot: snapshot,
            metricID: "livebench:overall",
            readings: [claudeReading, codexReading],
            preferences: prefs,
            now: now
        ))
        #expect(insight.recommendedModel.identity.providerKey == "openai")
        #expect(insight.preferredIsConstrained == true)
        #expect(insight.constrainedSummary?.contains("Claude") == true)
        #expect(insight.roomiesContext.bindingRemainingPercent == 80)
    }

    // MARK: - 6. Account Preservation & Legacy Preferences Migration

    @Test func legacyPreferencesAndMultiAccountQuotaContractRemainIntact() throws {
        // Legacy V35/V36 preferences JSON without any new multi-source keys must decode losslessly,
        // preserving roster, watchlist, councilLinks, publishedProviderIDs, and publishedComparisonIDs.
        let legacyJSON = Data("""
        {
          "roster": ["legacy-opus-high", "legacy-sol-med"],
          "watchlist": ["legacy-astra"],
          "comparisons": [],
          "councilLinks": {"legacy-opus-high": "claude|claude-opus-5-6|cli"},
          "publishedProviderIDs": ["anthropic", "openai"],
          "publishedComparisonIDs": ["legacy-opus-high", "legacy-sol-med"],
          "publishedLens": "executor"
        }
        """.utf8)
        let decoded = try JSONDecoder().decode(ModelIntelligencePreferences.self, from: legacyJSON)
        #expect(decoded.roster == ["legacy-opus-high", "legacy-sol-med"])
        #expect(decoded.watchlist == ["legacy-astra"])
        #expect(decoded.councilLinks == ["legacy-opus-high": "claude|claude-opus-5-6|cli"])
        #expect(decoded.publishedProviderIDs == ["anthropic", "openai"])
        #expect(decoded.publishedComparisonIDs == ["legacy-opus-high", "legacy-sol-med"])
        #expect(decoded.publishedLens == .executor)
        #expect(decoded.allowPrivateAAConnector == false)
        #expect(decoded.includePersistentModeInFilter == false)

        // Account-scoped QuotaEnvelope & shared xAI billing pool contract stays completely untouched
        let acctA = ProviderAccountID(provider: .grok, slot: nil)
        let acctB = ProviderAccountID(provider: .grokBot, slot: nil)
        let poolUUID = ProviderBillingPool.xaiUnifiedPoolID
        let qA = ProviderQuota(
            id: .grok, name: "Grok", kind: .cli, status: .ok, measuredAt: Date(),
            billingPoolID: "xai-unified", accountSlot: nil, sharedBillingPool: poolUUID
        )
        let qB = ProviderQuota(
            id: .grokBot, name: "Grok Bot", kind: .web, status: .ok, measuredAt: Date(),
            billingPoolID: "xai-unified", accountSlot: nil, sharedBillingPool: poolUUID
        )
        let env = QuotaEnvelope(
            origin: .collector,
            generatedAt: Date(),
            source: SourceDevice(id: "mac-1", name: "Mac"),
            providers: [qA, qB],
            accountScoped: true
        )
        let roundTrip = try JSONDecoder().decode(QuotaEnvelope.self, from: JSONEncoder().encode(env))
        #expect(roundTrip.providers.count == 2)
        #expect(roundTrip.providers[0].billingPoolID == "xai-unified")
        #expect(roundTrip.providers[1].billingPoolID == "xai-unified")
        #expect(roundTrip.providers[0].sharedBillingPool == poolUUID)
        #expect(roundTrip.providers[1].sharedBillingPool == poolUUID)
        #expect(roundTrip.providers[0].accountID == acctA)
        #expect(roundTrip.providers[1].accountID == acctB)
        #expect(roundTrip.accountScoped == true)
    }

    // MARK: - Helper: Minimal Stored-Method ZIP Builder for Offline ZipReader Test

    private func makeStoredZip(entries: [String: Data]) -> Data {
        var out = Data()
        var centralDir = Data()
        var count: UInt16 = 0

        func appendUInt16(_ d: inout Data, _ v: UInt16) {
            d.append(UInt8(v & 0xFF))
            d.append(UInt8((v >> 8) & 0xFF))
        }
        func appendUInt32(_ d: inout Data, _ v: UInt32) {
            d.append(UInt8(v & 0xFF))
            d.append(UInt8((v >> 8) & 0xFF))
            d.append(UInt8((v >> 16) & 0xFF))
            d.append(UInt8((v >> 24) & 0xFF))
        }

        for (name, payload) in entries.sorted(by: { $0.key < $1.key }) {
            let nameData = Data(name.utf8)
            let localOffset = UInt32(out.count)
            // Local file header
            appendUInt32(&out, 0x0403_4b50)
            appendUInt16(&out, 20)
            appendUInt16(&out, 0)
            appendUInt16(&out, 0) // stored
            appendUInt16(&out, 0)
            appendUInt16(&out, 0)
            appendUInt32(&out, 0)
            appendUInt32(&out, UInt32(payload.count))
            appendUInt32(&out, UInt32(payload.count))
            appendUInt16(&out, UInt16(nameData.count))
            appendUInt16(&out, 0)
            out.append(nameData)
            out.append(payload)

            // Central directory header
            appendUInt32(&centralDir, 0x0201_4b50)
            appendUInt16(&centralDir, 20)
            appendUInt16(&centralDir, 20)
            appendUInt16(&centralDir, 0)
            appendUInt16(&centralDir, 0) // stored
            appendUInt16(&centralDir, 0)
            appendUInt16(&centralDir, 0)
            appendUInt32(&centralDir, 0)
            appendUInt32(&centralDir, UInt32(payload.count))
            appendUInt32(&centralDir, UInt32(payload.count))
            appendUInt16(&centralDir, UInt16(nameData.count))
            appendUInt16(&centralDir, 0)
            appendUInt16(&centralDir, 0)
            appendUInt16(&centralDir, 0)
            appendUInt16(&centralDir, 0)
            appendUInt32(&centralDir, 0)
            appendUInt32(&centralDir, localOffset)
            centralDir.append(nameData)
            count += 1
        }

        let cdOffset = UInt32(out.count)
        out.append(centralDir)

        // End of Central Directory
        appendUInt32(&out, 0x0605_4b50)
        appendUInt16(&out, 0)
        appendUInt16(&out, 0)
        appendUInt16(&out, count)
        appendUInt16(&out, count)
        appendUInt32(&out, UInt32(centralDir.count))
        appendUInt32(&out, cdOffset)
        appendUInt16(&out, 0)
        return out
    }
}
