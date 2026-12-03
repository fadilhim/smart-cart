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
import SharedLogic

extension PairingInvitation {
    /// Decodes the payload the cart renders into its QR. Nil means the code is not one of ours.
    static func decode(fromQRCode code: String) -> PairingInvitation? {
        guard let data = code.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(PairingInvitation.self, from: data)
    }
}

struct QRScannerView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var companion: CompanionClient
    @State private var isScanning = true
    /// Shown when a code cannot be used. The payload itself is never echoed, it holds the secret.
    @State private var scanMessage: String?

    var body: some View {
        ZStack {
            // Dark background
            Color(red: 0.1, green: 0.1, blue: 0.1)
                .ignoresSafeArea()
            
            // Camera View
            DataScannerView(recognizedItems: $isScanning) { code in
                pair(with: code)
            }
            .ignoresSafeArea()
            
            // Overlay with frame
            VStack {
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
        .alert("Cannot pair", isPresented: Binding(get: { scanMessage != nil }, set: { if !$0 { scanMessage = nil } })) {
            Button("OK", role: .cancel) { scanMessage = nil }
        } message: {
            Text(scanMessage ?? "")
        }
        .onChange(of: companion.pairingError) { _, error in
            if let error { scanMessage = error }
        }
        .onChange(of: companion.isConnected) { _, isConnected in
            if isConnected {
                dismiss()
            }
        }
    }

    /// Only a fresh invitation from a cart's own QR is usable; anything else resumes scanning.
    private func pair(with code: String) {
        guard let invitation = PairingInvitation.decode(fromQRCode: code) else {
            scanMessage = "That is not an EasyCart pairing code."
            isScanning = true
            return
        }
        guard invitation.expiresAt > Date() else {
            scanMessage = "This pairing code has expired. Ask the cart to show a new one."
            isScanning = true
            return
        }
        companion.startPairing(with: invitation)
    }
}
