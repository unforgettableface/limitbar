import LimitBarKit
import SwiftUI

/// Open-source notices. LimitBar's MIT License (copyright dancik) must ship with every copy of Roomies.
struct AcknowledgementsView: View {
    var body: some View {
        List {
            Section {
                Text("Roomies is built on open-source software.")
                    .foregroundStyle(.secondary)
            }
            ForEach(Acknowledgements.notices) { n in
                Section {
                    licenseText(n.license)
                } header: {
                    Text(n.name)
                } footer: {
                    #if !os(watchOS) && !os(tvOS)
                    if let url = n.url { Link(url.absoluteString, destination: url) }
                    #else
                    if let url = n.url {
                        Text(url.absoluteString)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    #endif
                }
            }
        }
        .navigationTitle("Acknowledgements")
        #if !os(tvOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    @ViewBuilder
    private func licenseText(_ text: String) -> some View {
        let base = Text(text)
            .font(.system(.caption, design: .monospaced))
        #if !os(tvOS) && !os(watchOS)
        base.textSelection(.enabled)
        #else
        base
        #endif
    }
}
