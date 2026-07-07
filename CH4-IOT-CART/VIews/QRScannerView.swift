//
//  QRScannerView.swift
//  CH4-IOT-CART
//
//  Created by kiki on 01/07/26.
//

import SwiftUI
import VisionKit
import SwiftData
import AVFoundation

struct QRScannerView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var companion: CompanionClient
    @State private var isScanning = true

    var body: some View {
        ZStack {
            // Dark background
            Color(red: 0.1, green: 0.1, blue: 0.1)
                .ignoresSafeArea()
            
            // Camera View
            DataScannerView(recognizedItems: $isScanning) { code in
                print("Scanned QR: \(code)")
                
                companion.startBrowsing(for: code)
                
                isScanning = false
            }
            .ignoresSafeArea()
            
            // Overlay with frame
            VStack {
                Spacer()
                
                // Scanning frame
                RoundedRectangle(cornerRadius: 24)
                    .stroke(Color.white, lineWidth: 2)
                    .frame(width: 280, height: 280)
                    .background(
                        RoundedRectangle(cornerRadius: 24)
                            .fill(Color.white.opacity(0.1))
                    )
                
                Spacer()
                
                // Instruction text
                Text("Align barcode within the frame to scan")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundColor(.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 40)
                
                Spacer()
                    .frame(height: 60)
            }
        }
        .toolbar(.hidden, for: .tabBar)
        .navigationTitle("Scan QR Code")
        .navigationBarTitleDisplayMode(.inline)
    }
}
