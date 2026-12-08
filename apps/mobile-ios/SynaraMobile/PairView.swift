import SwiftUI
import SynaraKit
import UIKit
import VisionKit

struct PairView: View {
  @Environment(AppModel.self) private var model
  @State private var error: String?
  @State private var isScanning = false

  var body: some View {
    NavigationStack {
      VStack(spacing: 24) {
        Image(systemName: "iphone.and.arrow.forward")
          .font(.system(size: 56))
          .foregroundStyle(.tint)
        Text("Pair with your Mac")
          .font(.title.bold())
        Text("On your Mac, run `synara-pair` in Terminal and scan the code it shows. Both devices need Tailscale on.")
          .multilineTextAlignment(.center)
          .foregroundStyle(.secondary)

        if DataScannerViewController.isSupported {
          Button {
            isScanning = true
          } label: {
            Label("Scan Pairing Code", systemImage: "qrcode.viewfinder")
              .frame(maxWidth: .infinity)
          }
          .buttonStyle(.borderedProminent)
          .controlSize(.large)
        }

        Button {
          pair(UIPasteboard.general.string ?? "")
        } label: {
          Label("Paste Pairing Code", systemImage: "doc.on.clipboard")
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .controlSize(.large)

        if let error {
          Text(error)
            .foregroundStyle(.red)
            .multilineTextAlignment(.center)
        }
      }
      .padding(32)
      .sheet(isPresented: $isScanning) {
        QRScanner { code in
          isScanning = false
          pair(code)
        }
        .ignoresSafeArea()
      }
    }
  }

  private func pair(_ code: String) {
    do {
      try model.pair(code: code)
    } catch Pairing.ParseError.notTailscaleAddress {
      error = "That code points outside Tailscale, so it was not used."
    } catch {
      self.error = "That isn't a Synara pairing code."
    }
  }
}

/// A camera view that reports the first QR code it sees.
struct QRScanner: UIViewControllerRepresentable {
  let onCode: (String) -> Void

  func makeUIViewController(context: Context) -> DataScannerViewController {
    let scanner = DataScannerViewController(
      recognizedDataTypes: [.barcode(symbologies: [.qr])], isHighlightingEnabled: true)
    scanner.delegate = context.coordinator
    try? scanner.startScanning()
    return scanner
  }

  func updateUIViewController(_ controller: DataScannerViewController, context: Context) {}

  func makeCoordinator() -> Coordinator { Coordinator(onCode: onCode) }

  final class Coordinator: NSObject, DataScannerViewControllerDelegate {
    let onCode: (String) -> Void
    private var done = false

    init(onCode: @escaping (String) -> Void) { self.onCode = onCode }

    func dataScanner(
      _ scanner: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]
    ) {
      for case .barcode(let barcode) in items {
        guard !done, let code = barcode.payloadStringValue else { continue }
        done = true
        scanner.stopScanning()
        onCode(code)
      }
    }
  }
}
