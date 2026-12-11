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
                    Text(n.license)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                } header: {
                    Text(n.name)
                } footer: {
                    if let url = n.url { Link(url.absoluteString, destination: url) }
                }
            }
        }
        .navigationTitle("Acknowledgements")
        .navigationBarTitleDisplayMode(.inline)
    }
}
