import SwiftUI

struct NoteDrawing: View {
    @EnvironmentObject private var desk: Desk
    @State var draft: SketchDraft
    var attached: ((Saved) throws -> Void)?
    var cancel: (() -> Void)?
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SketchPad(draft: $draft, saveLabel: attached == nil ? "Save" : "Save & attach", cancel: cancel ?? { desk.panel = nil }) { page in
                do {
                    try desk.flush()
                    let item = try desk.store().saveSketch(page)
                    desk.accept(item)
                    if let attached { try attached(item); return }
                    desk.panel = nil
                    if page.base == nil { desk.visit(.item(item.id)) }
                } catch { errorMessage = error.localizedDescription }
            }
            if let errorMessage { Text(errorMessage).foregroundStyle(Color.rust) }
        }.padding(20).frame(width: min(950, max(490, desk.viewport.width - 100)),
                            height: min(680, max(365, desk.viewport.height - 110)))
    }
}
