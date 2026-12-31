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

struct NearbyPanel: View {
    @EnvironmentObject private var desk: Desk
    @State private var failure: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SheetTop("Connect iPhone or iPad")
            Text("Open the same workspace on both devices and join the same network. Allow Local Network for Formalith on both devices. If the Mac firewall asks, allow incoming connections for Formalith.")
            if let host = desk.nearbyHost {
                PairingDetails(host: host)
            } else {
                Text("Anyone with the pairing code can use your Codex subscription for short questions here. Only the question and chosen text go to the model. Tools and editing are off.")
                    .foregroundStyle(.secondary)
                Text("Access ends in two hours, when you switch workspaces or when you close the workspace window.")
                    .foregroundStyle(.secondary)
                if let failure { Text(failure).foregroundStyle(Color.rust) }
                Button("Start pairing") {
                    do { try desk.startNearby() } catch { failure = error.localizedDescription }
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .frame(width: 490, alignment: .leading)
        .padding(24)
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
                        Text("Open a passage, tap Ask on Mac and scan this code.")
                        Text("Keep the code private. Each question uses your Codex allowance.").foregroundStyle(.secondary)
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
