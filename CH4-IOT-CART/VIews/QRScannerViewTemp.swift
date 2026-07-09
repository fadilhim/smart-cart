//
//  QRScannerView.swift
//  CH4-IOT-CART
//
//  Created by kiki on 01/07/26.
//

import SwiftUI
import VisionKit
import SwiftData

struct QRScannerViewTemp: View {
    @Environment(\.modelContext) private var modelContext
    @ObservedObject var companion: CompanionClient
    @State private var isScanning = true

    var body: some View {
        ZStack {
            DataScannerView(recognizedItems: $isScanning) { code in
                print("Scanned QR: \(code)")
                
                companion.startBrowsing(for: code)
                
                isScanning = false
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
