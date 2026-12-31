import SwiftUI
import PencilKit

struct InkTools: Equatable {
    enum Tool: String, CaseIterable {
        case pen = "Pen", marker = "Highlighter", eraser = "Eraser"
        var icon: String {
            switch self {
            case .pen: "pencil.tip"
            case .marker: "highlighter"
            case .eraser: "eraser"
            }
        }
    }

    enum Tint: String, CaseIterable {
        case ink = "Automatic", blue = "Blue", green = "Green", red = "Red", gold = "Yellow", pink = "Pink"

        var color: Color {
            switch self {
            case .ink: .black
            case .blue: Color(red: 0.10, green: 0.36, blue: 0.91)
            case .green: Color(red: 0.03, green: 0.56, blue: 0.25)
            case .red: Color(red: 0.91, green: 0.18, blue: 0.14)
            case .gold: Color(red: 1, green: 0.78, blue: 0.08)
            case .pink: Color(red: 0.9, green: 0.16, blue: 0.52)
            }
        }

        func swatch(dark: Bool) -> Color {
            guard dark else { return color }
            if self == .ink { return .white }
            #if os(iOS)
            return Color(uiColor: PKInkingTool.convertColor(UIColor(color), from: .light, to: .dark))
            #else
            if #available(macOS 26.0, *) {
                return Color(cgColor: PKInkingToolReference.invertColor(NSColor(color).cgColor).takeUnretainedValue())
            }
            return color
            #endif
        }
    }

    var selected = Tool.pen
    var squeezed = false
    var tool: Tool { squeezed ? .eraser : selected }
    var pencilOnly = false
    var pen = Tint.ink
    var marker = Tint.gold
    var width = 1
    var tint: Tint {
        get { selected == .marker ? marker : pen }
        set {
            if selected == .marker { marker = newValue }
            else { pen = newValue; selected = .pen }
        }
    }
    var thickness: CGFloat { tool == .marker ? [12, 20, 30][width] : [1.7, 3.3, 5.5][width] }
}

private extension View {
    func inkTarget() -> some View {
        #if os(iOS)
        frame(width: 44, height: 44).contentShape(Rectangle())
        #else
        self
        #endif
    }
}

struct SketchThumbnail: View {
    let sketch: Sketch
    let load: (Sketch, Bool) async throws -> CGImage
    @Environment(\.colorScheme) private var scheme
    @State private var image: CGImage?
    @State private var failed = false

    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 1.5).resizable().scaledToFit()
                    .background(Theme.sketchPaper).clipShape(RoundedRectangle(cornerRadius: 9))
                    .accessibilityElement().accessibilityLabel("Handwritten work")
            } else if failed {
                Label("Sketch unavailable. Check the shared folder.", systemImage: "icloud.slash")
            } else { ProgressView().controlSize(.small) }
        }
        .task(id: scheme == .dark ? sketch.drawing : sketch.preview) {
            image = nil
            failed = false
            let result = try? await load(sketch, scheme == .dark)
            guard !Task.isCancelled else { return }
            image = result
            failed = result == nil
        }
    }
}

struct SketchPad: View {
    @Binding var draft: SketchDraft
    var saveLabel: String
    let cancel: () -> Void
    let save: (SketchDraft) -> Void
    @State private var tools = InkTools()
    @State private var undo: [PKDrawing] = []
    @State private var redo: [PKDrawing] = []
    @State private var discard = false
    @State private var clear = false
    @State private var initial: SketchDraft?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                #if os(iOS)
                Button("Cancel", systemImage: "xmark", action: requestClose)
                    .labelStyle(.iconOnly).keyboardShortcut(.cancelAction).inkTarget()
                TextField("Name this sketch", text: $draft.title, axis: .vertical).lineLimit(1...2)
                    .font(.headline).accessibilityLabel("Sketch name")
                #else
                TextField("Name this sketch", text: $draft.title).textFieldStyle(.plain).font(.headline)
                    .accessibilityLabel("Sketch name")
                Button("Cancel", action: requestClose).buttonStyle(.borderless).keyboardShortcut(.cancelAction)
                #endif
                Button(saveLabel) { save(draft) }.buttonStyle(ActionStyle(.primary)).fixedSize()
                    #if os(macOS)
                    .reviewControl("save-sketch")
                    #endif
                    .disabled(draft.title.nonempty == nil || draft.drawing.strokes.isEmpty)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { instruments; palette; Spacer(); history }.fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 8) { instruments; Spacer(); history }
                    ViewThatFits(in: .horizontal) {
                        palette.fixedSize()
                        ScrollView(.horizontal, showsIndicators: false) { palette }.fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .buttonStyle(.borderless)
            canvas.clipShape(RoundedRectangle(cornerRadius: 9))
                .accessibilityElement(children: .contain).accessibilityLabel("Drawing page")
        }
        .onAppear { initial = draft }
        .onChange(of: scenePhase) { _, phase in if phase != .active { tools.squeezed = false } }
        .onDisappear { tools.squeezed = false }
        .confirmationDialog("Discard unsaved strokes and changes?", isPresented: $discard) {
            Button("Discard changes", role: .destructive, action: cancel)
        }
        .confirmationDialog("Clear the drawing?", isPresented: $clear) {
            Button("Clear drawing", role: .destructive) { commit(PKDrawing()) }
        }
    }

    @ViewBuilder private var canvas: some View {
        #if os(iOS)
        let surface = PencilSurface(drawing: draft.drawing, tools: tools, grid: draft.grid, commit: commit)
        if #available(iOS 17.5, *) {
            surface.onPencilSqueeze { phase in
                switch phase {
                case .active: tools.squeezed = true
                case .ended, .failed: tools.squeezed = false
                }
            }
        } else { surface }
        #else
        ScrollView(.vertical) {
            ZStack {
                Theme.sketchPaper
                if draft.grid { DotPaper().allowsHitTesting(false) }
                MouseSurface(drawing: draft.drawing, tools: tools, commit: commit)
            }
            .aspectRatio(Sketch.page.width / Sketch.page.height, contentMode: .fit)
        }.background(Theme.sketchPaper)
        #endif
    }

    private var instruments: some View {
        ForEach(InkTools.Tool.allCases, id: \.self) { tool in
            Button {
                tools.selected = tool
            } label: {
                Image(systemName: tool.icon).frame(width: 31, height: 30)
                    .inkTarget()
                    .background(tools.tool == tool ? Color.accentColor.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 6))
            }.accessibilityLabel(tool.rawValue).help(tool.rawValue)
                .accessibilityAddTraits(tools.tool == tool ? .isSelected : [])
        }
    }

    private var palette: some View {
        HStack(spacing: 2) {
            ForEach(InkTools.Tint.allCases, id: \.self) { tint in
                Button { tools.tint = tint } label: {
                    let selected = tint == tools.tint && tools.tool != .eraser
                    Circle().fill(tint.swatch(dark: scheme == .dark)).frame(width: 20, height: 20)
                        .overlay(Circle().stroke(Theme.ink.opacity(0.18), lineWidth: 1)).padding(3)
                        .overlay(Circle().stroke(selected ? Theme.ink : .clear, lineWidth: 1.7))
                        .frame(width: 28, height: 30)
                        .inkTarget()
                }.accessibilityLabel(tint.rawValue).help(tint == .ink ? "Automatic · black on light, white on dark" : tint.rawValue)
                    .accessibilityAddTraits(tint == tools.tint && tools.tool != .eraser ? .isSelected : [])
            }
            Menu {
                Picker("Thickness", selection: $tools.width) {
                    Text("Fine").tag(0)
                    Text("Medium").tag(1)
                    Text("Bold").tag(2)
                }
            } label: { Image(systemName: "lineweight").frame(width: 27, height: 30).inkTarget() }
                .fixedSize().help("Thickness").accessibilityLabel("Thickness")
        }
    }

    private var history: some View {
        HStack(spacing: 3) {
            Button {
                guard let old = undo.popLast() else { return }
                redo.append(draft.drawing)
                draft.drawing = old
            } label: { Image(systemName: "arrow.uturn.backward").frame(width: 29, height: 30).inkTarget() }
                .disabled(undo.isEmpty).help("Undo").accessibilityLabel("Undo")
            Button {
                guard let next = redo.popLast() else { return }
                undo.append(draft.drawing)
                draft.drawing = next
            } label: { Image(systemName: "arrow.uturn.forward").frame(width: 29, height: 30).inkTarget() }
                .disabled(redo.isEmpty).help("Redo").accessibilityLabel("Redo")
            Menu {
                Toggle("Dot grid", isOn: $draft.grid)
                #if os(iOS)
                if UIDevice.current.userInterfaceIdiom == .pad {
                    Toggle("Apple Pencil only", isOn: $tools.pencilOnly)
                }
                #endif
                Button("Clear page", role: .destructive) { clear = true }.disabled(draft.drawing.strokes.isEmpty)
            } label: { Image(systemName: "ellipsis.circle").frame(width: 26, height: 30).inkTarget() }
                .fixedSize().help("Page options").accessibilityLabel("Page options")
        }
    }

    private func requestClose() {
        if let initial, initial.drawing != draft.drawing || initial.title != draft.title || initial.grid != draft.grid {
            discard = true
        } else { cancel() }
    }

    private func commit(_ drawing: PKDrawing) {
        guard drawing != draft.drawing else { return }
        undo.append(draft.drawing)
        if undo.count > 40 { undo.removeFirst() }
        redo.removeAll()
        draft.drawing = drawing
    }
}

private struct DotPaper: View {
    var body: some View {
        Canvas { context, size in
            let gap = max(8, size.width / 40)
            var dots = Path()
            for x in stride(from: gap, to: size.width, by: gap) {
                for y in stride(from: gap, to: size.height, by: gap) {
                    dots.addEllipse(in: CGRect(x: x - 0.8, y: y - 0.8, width: 1.6, height: 1.6))
                }
            }
            context.fill(dots, with: .color(.gray.opacity(0.4)))
        }
    }
}
