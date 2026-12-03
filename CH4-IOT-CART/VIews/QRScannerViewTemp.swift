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

struct QRScannerViewTemp: View {
    @Environment(\.modelContext) private var modelContext
    @ObservedObject var companion: CompanionClient
    @State private var isScanning = true

    var body: some View {
        ZStack {
            DataScannerView(recognizedItems: $isScanning) { code in
                guard let invitation = PairingInvitation.decode(fromQRCode: code) else {
                    isScanning = true
                    return
                }
                companion.startPairing(with: invitation)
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
