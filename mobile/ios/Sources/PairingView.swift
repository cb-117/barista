import BaristaShared
import AVFoundation
import SwiftUI
import VisionKit

struct PairingView: View {
    @Environment(CompanionStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var camera: Bool?
    @State private var requestingCamera = false
    @State private var scanned: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                if let scanned {
                    Text("Pair only with your own computer. Confirm this relay matches Phone settings on your computer.")
                    if let relay = try? PairedDevice.scan(scanned).relay {
                        Text(verbatim: relay.absoluteString).font(.body.monospaced())
                    } else { Text("Invalid or expired pairing code.").foregroundStyle(.red) }
                    Button("Verify pairing") {
                        Task {
                            if await store.pair(scanned) { dismiss() }
                            else { self.scanned = nil }
                        }
                    }.buttonStyle(.borderedProminent).disabled(store.busy)
                    if store.busy { ProgressView() }
                } else if camera == true {
                    QRScanner { scanned = $0 }
                    Text("Scan the one-time code in Barista’s Phone settings.")
                } else {
                    if camera == false {
                        Text("Camera unavailable. Enable access in Settings or paste a pairing code.")
                    } else {
                        Button("Scan QR code", systemImage: "qrcode.viewfinder") { requestingCamera = true }
                            .buttonStyle(.borderedProminent)
                    }
                    Text("For Windows or Linux, copy the one-time code from your own computer using a private channel.")
                        .font(.callout).foregroundStyle(.secondary)
                    PasteButton(payloadType: String.self) { values in
                        guard let text = values.first, text.utf8.count < 1024 else { return }
                        scanned = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                }
                if let error = store.error { Text(error).foregroundStyle(.secondary) }
            }
            .padding()
            .navigationTitle("Pair a computer")
            .toolbar { Button("Cancel") { dismiss() }.disabled(store.busy) }
            .interactiveDismissDisabled(store.busy)
            .task(id: requestingCamera) {
                guard requestingCamera else { return }
                let allowed = await AVCaptureDevice.requestAccess(for: .video)
                camera = allowed && DataScannerViewController.isSupported && DataScannerViewController.isAvailable
            }
        }
    }
}

private struct QRScanner: UIViewControllerRepresentable {
    var scanned: (String) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(scanned) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let reader = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])])
        reader.delegate = context.coordinator
        try? reader.startScanning()
        return reader
    }
    func updateUIViewController(_ uiViewController: DataScannerViewController, context: Context) {}

    @MainActor final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let scanned: (String) -> Void
        init(_ scanned: @escaping (String) -> Void) { self.scanned = scanned }
        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            for item in addedItems {
                if case let .barcode(code) = item, let value = code.payloadStringValue {
                    dataScanner.stopScanning()
                    scanned(value)
                    return
                }
            }
        }
    }
}
