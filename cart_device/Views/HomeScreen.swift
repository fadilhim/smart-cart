//
//  HomeScreen.swift
//  CH4-IOT-CART
//
//  Created by kiki on 07/07/26.
//

import SwiftUI
import SwiftData
import VisionKit

enum ScanPhase {
    case scanningBarcode
    case validatingItem
}

struct HomeScreen: View {
    @Environment(\.modelContext) private var modelContext
    @State private var scanPhase: ScanPhase = .scanningBarcode
    @StateObject private var cartManager = CartManager()
    @StateObject private var productDetector = ProductDetector()
    @State private var scannedCode = ""
    @State private var scanMessage = "Scan item barcode"
    
    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                HStack (spacing: 0) {
                    
                    
                    // LEFT SIDE
                    VStack {
                        Text("easycart")
                            .font(.title.weight(.bold))
                            .foregroundColor(.accent)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.leading, 40)
                            .padding(.top, 10)
                            .padding(.bottom, 20)
                        
                        Spacer()
                        
                        Text("Scan Items")
                            .font(.largeTitle.weight(.bold))
                            .padding(10)
                        
                        Text("Hold the barcode inside the frame to scan items")
                            .font(.body)
                            .padding(.bottom, 20)
                        
                        //CAMERA / REAL CAMERA FEED
                        ScannerView(scannedCode: $scannedCode)
                            .frame(height: 300)
                            .cornerRadius(10)
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.blue, lineWidth: 2))
                            .frame(maxWidth: 368, maxHeight: 368)
                            .padding(.bottom, 20)
                        
                        Text("Move the barcode closer!")
                            .font(.body)
                            .padding(.bottom, 20)
                            
                        Spacer()
                        
                        //use toolbar instead
                        HStack(spacing: 16) {
                            Button(action: { print("Map tapped") }) {
                                Image(systemName: "map.fill")
                                    .font(.title3.weight(.semibold))
                                    .foregroundColor(.text)
                                    .frame(width: 48, height: 48)
                                    .background(.ultraThinMaterial)
                                    .clipShape(Circle())
                            }
                            
                            Button(action: { print("List tapped") }) {
                                Image(systemName: "checklist")
                                    .font(.title3.weight(.semibold))
                                    .foregroundColor(.text)
                                    .frame(width: 48, height: 48)
                                    .background(.ultraThinMaterial)
                                    .clipShape(Circle())
                            }
                            
                            Spacer()
                            
                            Button(action: { print("Disconnect Cart tapped") }) {
                                Text("Disconnect Cart")
                                    .font(.body.weight(.medium))
                                    .foregroundColor(.text)
                                    .padding(.vertical, 12)
                                    .padding(.horizontal, 20)
                                    .background(.ultraThinMaterial)
                                    .clipShape(Capsule())
                            }
                        }
                        .padding(.bottom, 10)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 40)
                    }
                    .foregroundStyle(.white)
                    .background(.primaryGreen)
                    .frame(width: geometry.size.width * 0.4)
                  
                    //RIGHT SIDE
                    ZStack{
                        Rectangle()
                            .fill(Color.tertiaryGrey)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .ignoresSafeArea()
                        //mengcoba connect
                        if cartItems.isEmpty {
                            VStack{
                                VStack{
                                    Text("My Cart")
                                        .font(.largeTitle.weight(.bold))
                                        .foregroundStyle(Color.primaryGreen)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(.leading, 40)
                                    
                                    Text("View your scanned items")
                                        .font(.title3)
                                        .foregroundStyle(Color.text)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(.leading, 40)
                                }
                                
                                Spacer()
                                
                                Image(systemName: "cart")
                                    .font(.system(size: 100))
                                    .foregroundStyle(Color.secondaryText)
                                    .padding(.bottom,20)
                                
                                Text("Scan your first item to get started")
                                    .font(.title2)
                                    .foregroundStyle(Color.secondaryText)
                                
                                Spacer()
                                
                                ZStack{
                                    Rectangle()
                                        .fill(Color.background)
                                        .frame(maxWidth: .infinity, maxHeight: 128)
                                        
                                    HStack{
                                        
                                        VStack(alignment: .leading, spacing: 04) {
                                            Text("Total")
                                                .font(.body.weight(.bold))
                                                .foregroundColor(.text)
                                            
                                            Text("Rp-") // You will make this dynamic later
                                                .font(.largeTitle.weight(.bold))
                                                .foregroundColor(.primaryGreen)
                                        }
                                        .padding(.leading, 40)
                                        
                                        Spacer()
                                        
                                        Button(action: {
                                            print("Finish Shopping Tapped")
                                        }) {
                                            Text("Finish Shopping")
                                                .font(.body.weight(.semibold))
                                                .foregroundColor(.white)
                                                .padding(.vertical, 16)
                                                .padding(.horizontal, 24)
                                                .background(Color.primaryGreen)
                                                .clipShape(Capsule()) // Makes the perfect pill shape
                                        }
                                        .padding(.horizontal, 40)
                                        .padding(.vertical, 24)

                                    }
                                    
                                }
                            }
                            .ignoresSafeArea(edges: .bottom)
                        }
                        else {
                        CartListView()
                                    }
                    }
                }
            }
        }
        .onAppear {
            DataService.seedDatabase(context: modelContext)
            cartManager.modelContext = modelContext
        }
        .onChange(of: cartManager.verificationSuccess) { _, success in
            guard success else { return }

            productDetector.stopScanning()

            scannedCode = ""
            scanPhase = .scanningBarcode
            scanMessage = "Item verified. Scan next item."

            cartManager.verificationSuccess = false
        }
    }
    
    private func processScannedBarcode(_ barcode: String) {
        let result = cartManager.registerScan(barcode: barcode)

        switch result {
        case .matched(let product):
            scanMessage = "\(product.name) added"
            // FIXME: add to UI
            
            scanPhase = .validatingItem

            productDetector.cartManager = cartManager
            productDetector.startScanning()
//            let verify = cartManager.verifyItemInCart(detectedItemName: product.name)

        case .notFound(let barcode):
            scanMessage = "Barcode not found: \(barcode)"

        case .missingContext:
            scanMessage = "Cart is not ready yet"

        case .failed(let error):
            scanMessage = "Failed to verify item: \(error.localizedDescription)"
        case .notInCart(_):
            scanMessage = "Item not in cart"
        }
    }
}

#Preview {
    HomeScreen()
}
