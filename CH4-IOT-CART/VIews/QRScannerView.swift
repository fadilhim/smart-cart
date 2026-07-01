//
//  QRScannerView.swift
//  CH4-IOT-CART
//
//  Created by kiki on 01/07/26.
//

import SwiftUI
import VisionKit
import SwiftData
import SharedLogic

struct QRScannerView: View {
    @Environment(\.modelContext) private var modelContext
    @StateObject private var companion: CompanionClient // Initialize your client here
    @State private var isScanning = true

    init(modelContext: ModelContext) {
        _companion = StateObject(wrappedValue: CompanionClient(modelContext: modelContext))
    }

    var body: some View {
        ZStack {
            DataScannerView(recognizedItems: $isScanning) { code in
                print("Scanned QR: \(code)")
            }
            
            VStack {
                Text("Scan the Cart QR Code")
                    .font(.headline)
                    .padding()
                    .background(.ultraThinMaterial)
                    .cornerRadius(10)
                Spacer()
            }
        }
    }
}
