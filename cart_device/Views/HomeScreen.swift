//
//  HomeScreen.swift
//  CH4-IOT-CART
//
//  Created by kiki on 07/07/26.
//

import SwiftUI
import SwiftData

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
                                .font(.system(size: 25, weight: .bold))
                                .foregroundColor(.accent)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.leading, 40)
                                .padding(.top, 10)
                                .padding(.bottom, 20)
                        
                        Spacer()
                       
                        Text("Scan Items")
                            .font(.system(size: 32, weight: .bold))
                            .padding(10)
                        
                        Text("Hold the barcode inside the frame to scan items")
                            .font(.system(size: 17))
                            .padding(.bottom, 40)
                        
                        //PLACEHOLDER RECTANGLE FOR CAMERA
                        RoundedRectangle(cornerRadius: 16)
                            .fill(Color.background)
                            .frame(maxWidth: 368, maxHeight: 368)
                            .padding(.bottom, 40)
                       
                        Text("Move the barcode closer!")
                            .font(.system(size: 17))
                            .padding(.bottom, 20)
                            
                        
                        Spacer()
                        
                        //use toolbar instead
                        HStack (spacing: 16){
                                Button(action: {print("Map tapped")})
                                    {
                                        Image(systemName: "map.fill")
                                            .font(.system(size: 20, weight: .semibold))//is it semibold
                                            .foregroundColor(.text)
                                            .frame(width: 48, height: 48)
                                            .background(.ultraThinMaterial)
                                            .clipShape(Circle())
                                    }
                            NavigationLink(destination: ShoppingListTestView()) {
                                                            Image(systemName: "checklist")
                                                                .font(.system(size: 20, weight: .semibold))
                                                                .foregroundColor(.text)
                                                                .frame(width: 48, height: 48)
                                                                .background(.ultraThinMaterial)
                                                                .clipShape(Circle())
                                                        }
                                                        .buttonStyle(.plain)
                            
                            }
                        .padding(.bottom, 10)
                        
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, 40)
                   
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
                        VStack{
                            Text("My Cart")
                                .font(.system(size: 32, weight: .bold))
                                .foregroundStyle(Color.primaryGreen)
                            
                            Text("View your scanned items")
                                .font(.system(size: 20))
                                .foregroundStyle(Color.text)
                            
                            Spacer()
                            
                            Image(
                               systemName: "cart"
                            )
                            .font(.system(size: 100))
                            .foregroundStyle(Color.secondaryText)
                            
                            Text("Scan your first item to get started")
                                .font(.largeTitle)
                                .foregroundStyle(Color.secondaryText)
                            
                                                       
                            VStack{
                                Rectangle()
                                    .fill(Color.accent)
                                    .frame(maxWidth: .infinity, maxHeight: 128)
                                    .ignoresSafeArea()
                            }
                        }
                    }
                }
//                .background {
//                    Image(.pattern)
//                        .resizable()
//                        .edgesIgnoringSafeArea(.all)
//                }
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
