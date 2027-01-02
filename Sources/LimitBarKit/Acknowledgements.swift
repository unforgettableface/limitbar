import Foundation

/// Open-source notices shown in both apps (Mac menu bar app and iPhone companion).
/// Roomies is built on LimitBar by dancik, under the MIT License; the license requires this notice to ship
/// with every copy, including paid ones. Keep the text identical to the repository's LICENSE file.
public enum Acknowledgements {
    public struct Notice: Identifiable, Sendable {
        public var id: String { name }
        public let name: String
        public let url: URL?
        public let license: String
    }

    public static let notices: [Notice] = [
        Notice(name: "LimitBar", url: URL(string: "https://github.com/dancik/limitbar"), license: limitBarMIT),
        Notice(
            name: "LiveBench 2.0 (Published Leaderboard Results)",
            url: URL(string: "https://livebench.ai"),
            license: liveBenchCCBY4
        ),
        Notice(
            name: "Arena Leaderboard Dataset (lmarena-ai/leaderboard-dataset)",
            url: URL(string: "https://huggingface.co/datasets/lmarena-ai/leaderboard-dataset"),
            license: arenaCCBY4
        ),
        Notice(
            name: "Epoch AI · Capabilities & benchmarking (Internal Evaluations)",
            url: URL(string: "https://epoch.ai/benchmarks/use-this-data"),
            license: epochAICCBY4
        ),
        Notice(
            name: "OpenRouter Models API (Live Model Metadata)",
            url: URL(string: "https://openrouter.ai/docs/api_reference/models"),
            license: openRouterMetadataNotice
        ),
    ]

    public static let liveBenchCCBY4 = """
    LiveBench published leaderboard results (scores on livebench.ai and the release files behind them) are licensed under Creative Commons Attribution 4.0 International (CC BY 4.0): https://creativecommons.org/licenses/by/4.0/.
    Attribution: LiveBench (https://livebench.ai).
    LiveBench repository code and harness are licensed under Apache License 2.0 (https://github.com/LiveBench/LiveBench#license).
    """

    public static let arenaCCBY4 = """
    Arena Leaderboard Dataset (lmarena-ai/leaderboard-dataset) is published under Creative Commons Attribution 4.0 International (CC BY 4.0): https://creativecommons.org/licenses/by/4.0/.
    Attribution: Arena (https://arena.ai/leaderboard) · Dataset: https://huggingface.co/datasets/lmarena-ai/leaderboard-dataset.
    """

    public static let epochAICCBY4 = """
    Epoch AI, 'Capabilities & benchmarking'. Published online at epoch.ai. Retrieved from 'https://epoch.ai/benchmarks/use-this-data' [online resource].
    Epoch AI's own evaluation data is licensed under Creative Commons Attribution 4.0 International (CC BY 4.0): https://creativecommons.org/licenses/by/4.0/.
    External third-party benchmark runs hosted in the Epoch hub retain their original upstream licenses and are excluded from public display unless individually verified.
    """

    public static let openRouterMetadataNotice = """
    Model metadata, context windows, modalities, and pass-through API list pricing retrieved from OpenRouter's documented public Models API (GET https://openrouter.ai/api/v1/models), subject to OpenRouter Terms of Service (https://openrouter.ai/terms).
    Used strictly for live/cached metadata display — never redistributed as a static catalog and kept separate from observed provider subscription usage.
    """

    public static let limitBarMIT = """
    MIT License

    Copyright (c) 2026 dancik

    Permission is hereby granted, free of charge, to any person obtaining a copy
    of this software and associated documentation files (the "Software"), to deal
    in the Software without restriction, including without limitation the rights
    to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
    copies of the Software, and to permit persons to whom the Software is
    furnished to do so, subject to the following conditions:

    The above copyright notice and this permission notice shall be included in all
    copies or substantial portions of the Software.

    THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
    IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
    FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
    AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
    LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
    OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
    SOFTWARE.
    """
}
