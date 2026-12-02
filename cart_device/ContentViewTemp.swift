//
//  ContentViewTemp.swift
//  cart_device
//
//  Created by kiki on 30/06/26.
//
//  A one-column debug screen kept from before the cart screen existed. It is not used by the app; `ContentView`
//  is the real root. It scans a barcode, runs the rear camera against the same `VerificationCoordinator` the cart
//  screen uses, and shows the cart, so the verification core can be watched without the two-column layout.
//

import SwiftUI
import SwiftData
import SharedLogic

struct ContentViewTemp: View {
    @Environment(\.modelContext) private var modelContext

    @StateObject private var cartManager = CartManager()
    @StateObject private var rearCamera = ProductDetector()
    @StateObject private var verification: VerificationCoordinator

    @State private var isScanningBarcode = true
    @State private var scannedCode = ""
    @State private var message = "Scan a barcode"

    init() {
        let manager = CartManager()
        _cartManager = StateObject(wrappedValue: manager)
        _verification = StateObject(wrappedValue: VerificationCoordinator(cartManager: manager))
    }

    var body: some View {
        VStack(spacing: 10) {
            if isScanningBarcode {
                VStack(alignment: .leading) {
                    Text("Scan Barcode").font(.caption).fontWeight(.bold)
                    ScannerView(scannedCode: $scannedCode)
                        .frame(height: 300)
                        .cornerRadius(10)
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.blue, lineWidth: 2))
                }
            } else {
                VStack(alignment: .leading) {
                    HStack {
                        Text("Validating Cart").font(.caption).fontWeight(.bold)
                        Spacer()
                        Text(rearCamera.detectedItemName).font(.caption).foregroundColor(.green)
                    }

                    CameraPreview(session: rearCamera.captureSession)
                        .frame(height: 300)
                        .cornerRadius(10)
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.green, lineWidth: 2))
                }
            }

            Text(message).font(.caption)
            Text(verification.statusMessage).font(.caption2).foregroundColor(.accent)

            if verification.pendingReview != nil {
                HStack {
                    Button("Retry camera") { verification.retryCamera() }
                    Button("Confirm manually") { verification.confirmManually() }
                    Button("Cancel") { verification.cancel(reason: "cancelled on the debug screen") }
                }
                .font(.caption)
            }

            CartListView(cartManager: cartManager).frame(maxHeight: 150)
        }
        .padding(.horizontal)
        .onChange(of: scannedCode) { _, code in
            guard !code.isEmpty else { return }
            scannedCode = ""
            scan(code)
        }
        .onAppear {
            rearCamera.verificationCoordinator = verification
            cartManager.modelContext = modelContext
            DataService.seedDatabase(context: modelContext)
        }
    }

    private func scan(_ barcode: String) {
        switch cartManager.registerScan(barcode: barcode) {
        case .success(let product):
            message = "Now place \(product.name) in the cart"
            isScanningBarcode = false
            verification.begin(productID: ProductID(product.barcode), expectedLabel: product.aiLabel)
            rearCamera.startScanning()
        case .failure(.notFound(let barcode)):
            message = "Barcode not found: \(barcode)"
        case .failure(.cartNotReady):
            message = "Cart is not ready yet"
        case .failure(.readFailed(let error)):
            message = "Failed to read the catalog: \(error.localizedDescription)"
        }
    }
}
