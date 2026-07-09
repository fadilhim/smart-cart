//
//  DataScannerView.swift
//  CH4-IOT-CART
//
//  Created by kiki on 01/07/26.
//

import SwiftUI
import VisionKit

struct DataScannerView: UIViewControllerRepresentable {
    @Binding var recognizedItems: Bool
    var onCodeScanned: (String) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let controller = DataScannerViewController(
            recognizedDataTypes: [.barcode()],
            isHighFrameRateTrackingEnabled: true,
            isHighlightingEnabled: true
        )
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ uiViewController: DataScannerViewController, context: Context) {
        // Start or stop scanning based on the recognizedItems state
        if recognizedItems {
            try? uiViewController.startScanning()
        } else {
            uiViewController.stopScanning()
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    class Coordinator: NSObject, DataScannerViewControllerDelegate {
        var parent: DataScannerView
        init(_ parent: DataScannerView) { self.parent = parent }

        // THIS IS THE MAGIC: Automatically triggered when a barcode enters the camera view
        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            // Guard to prevent multiple triggers if the camera detects the same QR multiple times rapidly
            guard parent.recognizedItems else { return }

            for item in addedItems {
                if case let .barcode(barcode) = item {
                    if let payload = barcode.payloadStringValue {
                        parent.recognizedItems = false // Lock the state immediately
                        parent.onCodeScanned(payload)
                        dataScanner.stopScanning() // Stop the camera scanner
                        break
                    }
                }
            }
        }

        // Optional: Keep didTapOn as a fallback just in case, or remove it entirely
        func dataScanner(_ dataScanner: DataScannerViewController, didTapOn item: RecognizedItem) {
            guard parent.recognizedItems else { return }

            if case let .barcode(barcode) = item {
                if let payload = barcode.payloadStringValue {
                    parent.recognizedItems = false
                    parent.onCodeScanned(payload)
                    dataScanner.stopScanning()
                }
            }
        }
    }
}
