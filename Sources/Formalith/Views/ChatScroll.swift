import SwiftUI

struct TranscriptState: Codable, Equatable {
    let chat: UUID
    let offset: CGFloat
    let range: CGFloat
    let following: Bool
    let paused: Bool
    let readingPosition: CGFloat?
}

struct ChatPosition {
    var offset: CGFloat?
    var paused = false
    var following: Bool { offset == nil && !paused }

    mutating func moved(to y: CGFloat, range: CGFloat) {
        guard range > 0 else { return }
        let value = min(range, max(0, y))
        offset = !paused && value >= range - 3 ? nil : value
    }
}

struct ChatScroll: NSViewRepresentable {
    let desk: Desk
    let chat: UUID
    @Binding var follow: Bool
    let anchor: UUID?
    let jump: (UUID) -> Void

    func makeNSView(context: Context) -> Probe { Probe(self) }

    func updateNSView(_ view: Probe, context: Context) {
        view.update(self)
    }

    static func dismantleNSView(_ view: Probe, coordinator: ()) { view.disconnect() }

    final class Probe: NSView {
        var owner: ChatScroll
        weak var scroll: NSScrollView?
        var live = false
        var aligning = false
        var queued = false
        var target: UUID?
        var position: ChatPosition {
            get { owner.desk.chatPositions[owner.chat] ?? ChatPosition() }
            set { owner.desk.chatPositions[owner.chat] = newValue }
        }

        init(_ owner: ChatScroll) {
            self.owner = owner
            target = owner.anchor
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            disconnect()
            guard window != nil, let enclosingScrollView else { return }
            scroll = enclosingScrollView
            owner.desk.transcript = self
            let center = NotificationCenter.default
            center.addObserver(self, selector: #selector(begin), name: NSScrollView.willStartLiveScrollNotification, object: scroll)
            center.addObserver(self, selector: #selector(moved), name: NSScrollView.didLiveScrollNotification, object: scroll)
            center.addObserver(self, selector: #selector(end), name: NSScrollView.didEndLiveScrollNotification, object: scroll)
            enclosingScrollView.contentView.postsBoundsChangedNotifications = true
            center.addObserver(self, selector: #selector(changed), name: NSView.boundsDidChangeNotification, object: scroll?.contentView)
            enclosingScrollView.documentView?.postsFrameChangedNotifications = true
            center.addObserver(self, selector: #selector(resized), name: NSView.frameDidChangeNotification, object: scroll?.documentView)
            align()
        }

        func disconnect() {
            NotificationCenter.default.removeObserver(self)
            if owner.desk.transcript === self { owner.desk.transcript = nil }
            scroll = nil
        }

        func update(_ current: ChatScroll) {
            let different = owner.chat != current.chat || owner.anchor != current.anchor
            owner = current
            if different { target = owner.anchor }
            if position.following && owner.follow { target = nil }
            align()
        }

        var snapshot: TranscriptState {
            TranscriptState(chat: owner.chat, offset: offset, range: range, following: position.following,
                            paused: position.paused, readingPosition: position.offset)
        }

        func pause() {
            position = ChatPosition(offset: offset, paused: true)
            target = nil
        }

        private var range: CGFloat {
            guard let scroll else { return 0 }
            return max(0, (scroll.documentView?.bounds.height ?? 0) - scroll.contentSize.height)
        }

        private var offset: CGFloat {
            guard let scroll else { return 0 }
            let y = scroll.contentView.bounds.minY
            return scroll.documentView?.isFlipped == false ? range - y : y
        }

        @objc private func begin() { live = true; target = nil }
        @objc private func end() { moved(); live = false }
        @objc private func resized() { align() }

        @objc private func changed() {
            guard !aligning else { return }
            if live || NSApp.currentEvent?.type == .scrollWheel || NSApp.currentEvent?.type == .leftMouseDragged { moved() }
            else if position.following { align() }
        }

        @objc private func moved() {
            guard !aligning, let scroll, scroll.window != nil else { return }
            target = nil
            position.moved(to: offset, range: range)
            if owner.follow != position.following { owner.follow = position.following }
        }

        private func align() {
            guard !queued, !aligning else { return }
            queued = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.queued = false
                guard !self.live, let scroll = self.scroll, scroll.window != nil, self.owner.chat == self.owner.desk.activeChat else { return }
                self.aligning = true
                defer { self.aligning = false }
                if let target = self.target {
                    self.owner.jump(target)
                } else {
                    let y = min(self.range, self.position.offset ?? self.range)
                    guard abs(self.offset - y) > 0.5 else { return }
                    let origin = scroll.documentView?.isFlipped == false ? self.range - y : y
                    scroll.contentView.scroll(to: NSPoint(x: 0, y: origin))
                    scroll.reflectScrolledClipView(scroll.contentView)
                }
            }
        }
    }
}
