import AppKit
import SwiftUI

@MainActor
extension Desk {
    static var reviewingWindow: Bool {
        let args = CommandLine.arguments
        return args.count >= 4 && args[1] == "--gui" && args[3] == "--verify-ui"
    }

    static var reviewingCodex: Bool {
        reviewingWindow && CommandLine.arguments.dropFirst(4).first == "--live-codex"
    }
}

private struct ReviewControl: NSViewRepresentable {
    let name: String
    let value: String
    final class Indicator: NSView {
        var name = ""
        var value = ""
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> Indicator { Indicator() }
    func updateNSView(_ view: Indicator, context: Context) {
        view.name = name
        view.value = value
    }
}

extension View {
    @MainActor
    func reviewControl(_ name: String, value: String = "") -> some View {
        accessibilityIdentifier(name).background {
            if Desk.reviewingWindow {
                ReviewControl(name: name, value: value).allowsHitTesting(false)
            }
        }
    }
}
