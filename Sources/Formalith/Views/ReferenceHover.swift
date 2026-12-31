import SwiftUI

@MainActor
final class ReferenceHover {
    private var wait: Task<Void, Never>?
    private var popover: NSPopover?
    private var inside = false

    func close() {
        wait?.cancel()
        popover?.close()
        popover = nil
        inside = false
    }

    func leave() {
        wait?.cancel()
        wait = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(210)) } catch { return }
            if self?.inside == false { self?.close() }
        }
    }

    func show<Card: View>(at rect: CGRect, in view: NSView, card: @escaping () -> Card?) {
        close()
        guard UserDefaults.standard.object(forKey: "reference.hover") as? Bool != false else { return }
        wait = Task { [weak self, weak view] in
            do { try await Task.sleep(for: .milliseconds(255)) } catch { return }
            guard let self, let view, view.window != nil, rect.intersects(view.visibleRect) else { return }
            guard let card = card() else { return }
            let content = card.onHover { [weak self] over in
                self?.inside = over
                if !over { self?.leave() }
            }
            let panel = NSPopover()
            panel.contentViewController = NSHostingController(rootView: content)
            panel.animates = false
            panel.behavior = .transient
            self.popover = panel
            panel.show(relativeTo: rect, of: view, preferredEdge: .maxY)
            panel.contentViewController?.view.window?.identifier = NSUserInterfaceItemIdentifier("reference-preview")
        }
    }
}

struct ReferenceAnchor: NSViewRepresentable {
    let ref: Reference
    let desk: Desk

    func makeNSView(context: Context) -> Anchor { Anchor() }

    func updateNSView(_ view: Anchor, context: Context) {
        if view.ref != ref || view.desk !== desk { view.hover.close() }
        view.ref = ref
        view.desk = desk
    }

    static func dismantleNSView(_ view: Anchor, coordinator: Void) { view.hover.close() }

    final class Anchor: NSView {
        weak var desk: Desk?
        var ref: Reference?
        let hover = ReferenceHover()
        private var tracking: NSTrackingArea?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            guard tracking == nil else { return }
            let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self)
            addTrackingArea(area)
            tracking = area
        }

        override func mouseEntered(with event: NSEvent) {
            guard let ref, let desk, let library = desk.library else { return }
            hover.show(at: bounds, in: self) {
                ReferenceCard(ref: ref, library: library, label: desk.state.caption(ref),
                              earlier: desk.state.current[ref.record]?.revision != ref.revision)
                    .environmentObject(desk)
            }
        }

        override func mouseExited(with event: NSEvent) { hover.leave() }
    }
}
