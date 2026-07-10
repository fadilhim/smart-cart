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
                ZStack {
                    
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
                 
//which one is better
//                        .overlay(
//                            Image("WavePattern2")
//                                .resizable()
//                                .scaledToFill()
//                                .opacity(0.1)
//                                .allowsHitTesting(false)
//                        )
//                        .ignoresSafeArea(edges: .all)
                    
                    HStack (spacing: 0) {


                        // LEFT SIDE
                        VStack {
                            HStack(spacing: 0) {
                                HStack(spacing: 0) {
                                    Text("easy")
                                        .font(
                                            .system(
                                                size: 24,
                                                weight: .bold,
                                                design: .rounded
                                            )
                                        )
                                        .foregroundColor(.background)
                                    Text("cart")
                                        .font(
                                            .system(
                                                size: 24,
                                                weight: .bold,
                                                design: .rounded
                                            )
                                        )
                                        .foregroundColor(.accent)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.leading, 40)
                                .padding(.top, 10)
                                .padding(.bottom, 20)
                                Spacer()
                            }
                            

                            
//                            Text("easycart")
//                                .font(.title.weight(.bold))
//                                .foregroundColor(.accent)
//                                .frame(maxWidth: .infinity, alignment: .leading)
//                                .padding(.leading, 40)
//                                .padding(.top, 10)
//                                .padding(.bottom, 20)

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
                            //weird kenapa ga muncul di simulator warna barunya
                                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.background, lineWidth: 2))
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
                        .frame(width: geometry.size.width * 0.4)

                        //RIGHT SIDE
                        
                        ZStack{
                          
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

                                CartListView()

                                Spacer()

                            }
                            .ignoresSafeArea(edges: .bottom)
                        }
                    }
                }
            }
        }
       
        .onAppear {
            cartManager.modelContext = modelContext
            DataService.seedDatabase(context: modelContext)
        }
        .onChange(of: cartManager.verificationSuccess) { _, success in
            guard success else { return }

            productDetector.stopScanning()

            scannedCode = ""
            scanPhase = .scanningBarcode
            scanMessage = "Item verified. Scan next item."

            cartManager.verificationSuccess = false
        }
        .onChange(of: scannedCode) { oldValue, newValue in
            if !newValue.isEmpty {
                print("onchange scannedCode: \(newValue)")
                processScannedBarcode(newValue)
//                let result = cartManager.registerScan(barcode: newValue)
//                switch result {
//                case .matched:
//                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
//                        isScanningBarcode = false
//                    }
//                default:
//                    showInvalidAlert = true
//                }
//                scannedCode = ""
            }
        }
    }
    
    private func processScannedBarcode(_ barcode: String) {
        let result = cartManager.registerScan(barcode: barcode)

        switch result {
            case .matched(let product):
                print("product: \(product.name)")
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
