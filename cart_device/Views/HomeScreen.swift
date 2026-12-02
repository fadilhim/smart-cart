//
//  HomeScreen.swift
//  CH4-IOT-CART
//
//  Created by kiki on 07/07/26.
//

import SwiftUI
import SwiftData

private enum ScanPhase {
    case scanningBarcode
    case validatingItem
}

struct HomeScreen: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @EnvironmentObject private var connectionManager: CartServer
    @Query(sort: \GroceryItem.dateAdded, order: .reverse) private var cartItems: [GroceryItem]
    @State private var scanPhase: ScanPhase = .scanningBarcode
    @StateObject private var cartManager = CartManager()
    @StateObject private var productDetector = ProductDetector()
    @State private var scannedCode = ""
    @State private var scanMessage = "Scan the item barcode"
    @State private var didResetHomeSession = false
    
    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                ZStack{
                    //RECTANGLES
                        HStack(spacing: 0) {
                            
                            Rectangle()
                                .fill(.primaryGreen)
                                .frame(width: geometry.size.width * 0.4)
                            
                            Rectangle()
                                .fill(Color.tertiaryGrey)
                                .frame(width: geometry.size.width * 0.6)
                        }
                        .ignoresSafeArea()
                        
                        Image("WavePattern2")
                            .resizable()
                            .scaledToFill()
                            .opacity(0.05)
                            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                            .ignoresSafeArea()
                            .allowsHitTesting(false)
                    
                    HStack(spacing: 0) {
                       
                        VStack {
                            Text("easycart")
                                .font(.title2.weight(.bold))
                                .foregroundColor(.accent)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.leading, 40)
                                .padding(.top, 10)
                                .padding(.bottom, 20)
                            
                            Spacer()
                            
                            Text("Scan Items")
                                .font(.largeTitle.weight(.bold))
                                .padding(10)
                            
                            if !dynamicTypeSize.isAccessibilitySize {
                                Text("Hold the barcode inside the frame to scan items")
                                    .font(.body)
                                    .padding(.bottom, 20)
                            }
                            
                            if scanPhase == .scanningBarcode && !cartManager.isRemovingItem {
                                ScannerView(scannedCode: $scannedCode)
                                    .frame(height: 300)
                                    .cornerRadius(10)
                                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.blue, lineWidth: 2))
                                    .frame(maxWidth: 368, maxHeight: 368)
                                    .padding(.bottom, 20)
                            } else {
                                scannerPlaceholder
                                    .frame(height: 300)
                                    .frame(maxWidth: 368, maxHeight: 368)
                                    .padding(.bottom, 20)
                            }
                            
                            Text(scanMessage)
                                .font(.body)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 24)
                                .padding(.bottom, 20)
                            
                            Spacer()
                            
                            HStack(spacing: 16) {
                                NavigationLink {
                                    MapView()
                                } label: {
                                    Image(systemName: "map.fill")
                                        .font(.title3.weight(.semibold))
                                        .foregroundStyle(Color.primaryGreen)
                                        .frame(width: 52, height: 52)
                                        .background(.white, in: Circle())
                                }
                                .buttonStyle(.plain)

                                NavigationLink {
                                    ShoppingListView()
                                } label: {
                                    Image(systemName: "checklist")
                                        .font(.title3.weight(.semibold))
                                        .foregroundStyle(Color.primaryGreen)
                                        .frame(width: 52, height: 52)
                                        .background(.white, in: Circle())
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.bottom, dynamicTypeSize.isAccessibilitySize ? 28 : 10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.leading, 40)
                        }
                        .foregroundStyle(.white)
//                        .background(.primaryGreen)
                        .frame(width: geometry.size.width * 0.4)
                        ZStack {
                            Rectangle()
                                .fill(Color.clear)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .ignoresSafeArea()
                            
                            if cartItems.isEmpty {
                                emptyCartView
                            } else {
                                CartListView(cartManager: cartManager)
                            }
                        }
                    }
                
                    }
                
                
              
//                .ignoresSafeArea()

                
            }
        }
       
        .onAppear {
            DataService.seedDatabase(context: modelContext)
            cartManager.modelContext = modelContext
            // Every applied cart command publishes to the phone from here on, and a phone that has just
            // established is sent the cart immediately. With no phone connected both are no-ops.
            cartManager.snapshotPublisher = connectionManager
            connectionManager.snapshotSource = cartManager
            resetHomeSessionIfNeeded()
        }
        .onChange(of: scannedCode) { _, code in
            guard !code.isEmpty, scanPhase == .scanningBarcode, !cartManager.isRemovingItem else { return }
            processScannedBarcode(code)
        }
        .onChange(of: cartManager.cartErrorMessage) { _, message in
            guard let message else { return }

            // The cart refused or could not store the change: say why on the line the scanner already uses, and
            // put the scanner back so the item can be scanned again.
            scanPhase = .scanningBarcode
            scanMessage = message
            cartManager.cartErrorMessage = nil
        }
        .onChange(of: cartManager.verificationSuccess) { _, success in
            guard success else { return }

            productDetector.stopScanning()

            scannedCode = ""
            scanPhase = .scanningBarcode
            scanMessage = "Item verified. Scan the next item."

            cartManager.verificationSuccess = false
        }
    }
    
    private var scannerPlaceholder: some View {
        RoundedRectangle(cornerRadius: 10)
            .fill(Color.white.opacity(0.18))
            .overlay {
                VStack(spacing: 12) {
                    Image(systemName: scanPhase == .validatingItem ? "cart.badge.plus" : "barcode.viewfinder")
                        .font(.system(size: 48, weight: .semibold))
                    Text(scanPhase == .validatingItem ? "Waiting for item validation" : "Scanner paused")
                        .font(.body.weight(.medium))
                }
                .foregroundStyle(.white)
            }
    }
    
    private var emptyCartView: some View {
        VStack {
            VStack {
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
                .padding(.bottom, 20)
            
            Text("Scan your first item to get started")
                .font(.title2)
                .foregroundStyle(Color.secondaryText)
            
            Spacer()
            
            ZStack {
                Rectangle()
                    .fill(Color.background)
                    .frame(maxWidth: .infinity, maxHeight: 128)
                    
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Total")
                            .font(.body.weight(.bold))
                            .foregroundColor(.text)
                        
                        Text("Rp-")
                            .font(.largeTitle.weight(.bold))
                            .foregroundColor(.primaryGreen)
                    }
                    .padding(.leading, 40)
                    
                    Spacer()
                    
                    NavigationLink {
                        PaymentView()
                    } label: {
                        Text("Finish Shopping")
                            .font(.body.weight(.semibold))
                            .foregroundColor(.white)
                            .padding(.vertical, 16)
                            .padding(.horizontal, 24)
                            .background(Color.primaryGreen)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 40)
                    .padding(.vertical, 24)
                }
            }
        }
        .ignoresSafeArea(edges: .bottom)
    }
    
    private func resetHomeSessionIfNeeded() {
        guard !didResetHomeSession else { return }
        didResetHomeSession = true
        
        productDetector.stopScanning()
        cartManager.resetSession()
        scannedCode = ""
        scanPhase = .scanningBarcode
        scanMessage = "Scan the item barcode"
        
    }
    
    private func processScannedBarcode(_ barcode: String) {
        let result = cartManager.registerScan(barcode: barcode)

        switch result {
        case .matched(let product):
            scanMessage = "Now place \(product.name) in the cart"
            scanPhase = .validatingItem

            productDetector.cartManager = cartManager
            productDetector.startScanning()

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
