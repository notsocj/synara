import SwiftUI
import SynaraKit
import UIKit
import VisionKit

struct PairView: View {
  @Environment(AppModel.self) private var model
  @State private var error: String?
  @State private var isScanning = false

  var body: some View {
    VStack(spacing: 0) {
      Spacer()
      VStack(spacing: 10) {
        Text("Synara")
          .font(.system(size: 40, weight: .semibold))
          .tracking(-1)
          .foregroundStyle(Theme.foreground)
        Text("Pair with your Mac")
          .font(.system(size: 20))
          .foregroundStyle(Theme.muted)
      }
      Spacer()
      VStack(spacing: 12) {
        Text("On your Mac, run `synara-pair` in Terminal and scan the code it shows. Both devices need Tailscale on.")
          .font(.system(size: 15))
          .foregroundStyle(Theme.muted)
          .multilineTextAlignment(.center)
          .padding(.bottom, 10)

        if DataScannerViewController.isSupported {
          Button { isScanning = true } label: {
            Label { Text("Scan Pairing Code") } icon: { SolarIcon("qr", size: 22) }
              .font(.system(size: 17, weight: .semibold))
              .foregroundStyle(Theme.onForeground)
              .frame(maxWidth: .infinity, minHeight: 54)
              .background(Theme.foreground, in: .capsule)
          }
          .buttonStyle(PressableStyle())
        }

        // The system Paste button reads the clipboard without iOS's "Allow Paste" prompt.
        PasteButton(payloadType: String.self) { strings in
          pair(strings.first ?? "")
        }
        .buttonBorderShape(.capsule)
        .controlSize(.large)
        .tint(Theme.surfaceRaised)

        if let error {
          Text(error)
            .font(.system(size: 14))
            .foregroundStyle(Theme.danger)
            .multilineTextAlignment(.center)
            .transition(.opacity)
        }
      }
      .animation(Theme.quick, value: error)
    }
    .padding(.horizontal, 28)
    .padding(.bottom, 24)
    .sheet(isPresented: $isScanning) {
      QRScanner { code in
        isScanning = false
        pair(code)
      }
      .ignoresSafeArea()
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
