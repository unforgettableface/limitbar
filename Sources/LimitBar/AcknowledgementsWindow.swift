import AppKit
import LimitBarKit
import SwiftUI

/// A small window with the open-source notices (LimitBar's MIT License, copyright dancik).
@MainActor
enum AcknowledgementsWindow {
    private static var window: NSWindow?

    static func show() {
        if let w = window {
            NSApp.activate(ignoringOtherApps: true)
            w.makeKeyAndOrderFront(nil)
            return
        }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 460),
                         styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        w.title = "Acknowledgements"
        w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: AcknowledgementsContent())
        w.center()
        window = w
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }
}

private struct AcknowledgementsContent: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Roomies is built on open-source software.")
                    .font(.system(size: 13, weight: .medium))
                ForEach(Acknowledgements.notices) { n in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(n.name).font(.system(size: 13, weight: .semibold))
                            if let url = n.url { Link(url.absoluteString, destination: url).font(.system(size: 11)) }
                        }
                        Text(n.license)
                            .font(.system(size: 11, design: .monospaced))
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minWidth: 460, minHeight: 360)
    }
}
