import CoreImage.CIFilterBuiltins
import SwiftUI

struct NearbyIndicator: View {
    @EnvironmentObject private var desk: Desk
    @ObservedObject var host: NearbyHost

    var body: some View {
        if host.running {
            Button { desk.panel = .nearby } label: {
                Label(host.responding ? "Answering" : "Mobile on", systemImage: "iphone")
            }
            .buttonStyle(.plain)
            .help("Mobile access")
        }
    }
}

struct GuestAccess: View {
    @EnvironmentObject private var desk: Desk
    @State private var failure: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("On a phone or iPad with a copy of this workspace, open a passage and choose Ask about this.")
            if let host = desk.nearbyHost {
                PairingDetails(host: host)
            } else {
                Text("Anyone with this code can ask short questions and use Calculator. Codex receives the question and any selected text or image. SymPy runs reviewed expressions locally. Guest access cannot edit this Mac’s workspace.")
                    .foregroundStyle(.secondary)
                Text("Access ends in two hours, when you switch workspaces or when you close the workspace window.")
                    .foregroundStyle(.secondary)
                if let failure { Text(failure).foregroundStyle(Color.rust) }
                Button("Start guest access") {
                    do { try desk.startNearby() } catch { failure = error.localizedDescription }
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct PairingDetails: View {
    @EnvironmentObject private var desk: Desk
    @ObservedObject var host: NearbyHost
    @State private var copied = false

    var body: some View {
        if !host.running {
            Text(host.failure ?? "Mobile access ended.")
            Button("Pair again") { desk.stopNearby() }
        } else {
            if host.ready {
                HStack(spacing: 22) {
                    if let image = host.session.pairingImage {
                        Image(decorative: image, scale: 1)
                            .interpolation(.none).resizable().scaledToFit().frame(width: 202)
                            .accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Open a passage, tap Ask about this and scan this code.")
                        Text("Keep the code private. Questions and image readings use your Codex allowance. Calculations run locally.").foregroundStyle(.secondary)
                        Button(copied ? "Code copied" : "Copy pairing code") {
                            let board = NSPasteboard.general
                            board.clearContents()
                            copied = board.setString(host.session.code, forType: .string)
                            let change = board.changeCount
                            host.onStop = {
                                if board.changeCount == change { board.clearContents() }
                            }
                        }
                    }
                }
            } else { ProgressView("Starting local access…") }
            HStack {
                Text("Access until \(host.expires.formatted(date: .omitted, time: .shortened))")
                Spacer()
                Button("Stop access", role: .destructive) { desk.stopNearby() }
            }
        }
    }
}

extension NearbySession {
    var pairingImage: CGImage? { code.pairingImage }
}

extension String {
    var pairingImage: CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(utf8)
        guard let image = filter.outputImage else { return nil }
        let area = image.extent.insetBy(dx: -4, dy: -4)
        let padded = image.composited(over: CIImage(color: .white).cropped(to: area))
        let scaled = padded.transformed(by: CGAffineTransform(scaleX: 6, y: 6))
        return CIContext().createCGImage(scaled, from: scaled.extent)
    }
}
