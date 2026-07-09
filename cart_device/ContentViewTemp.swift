//
//  ContentView.swift
//  cart_device
//
//  Created by kiki on 30/06/26.
//

import SwiftUI
import SwiftData

import SwiftUI
import SwiftData

struct ContentViewTemp: View {
    @Environment(\.modelContext) private var modelContext
    
    @StateObject private var connectionManager = CartServer()
    @StateObject private var cartManager = CartManager()
    @StateObject private var rearCamera = ProductDetector()
    
    @State private var isScanningBarcode: Bool = true
    @State private var scannedCode: String = ""
    @State private var showInvalidAlert: Bool = false

    var body: some View {
        VStack {
//            if connectionManager.isConnected {
                
                VStack(spacing: 10) {
                    if isScanningBarcode {
                        // FRONT CAMERA
                        VStack(alignment: .leading) {
                            Text("Scan Barcode").font(.caption).fontWeight(.bold)
                            ScannerView(scannedCode: $scannedCode)
                                .frame(height: 300)
                                .cornerRadius(10)
                                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.blue, lineWidth: 2))
                        }
                    } else {
                        // REAR CAMERA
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
                                .overlay(
                                    VStack {
                                        if cartManager.verificationSuccess {
                                            Text("Verified")
                                                .font(.largeTitle).bold()
                                                .foregroundColor(.white)
                                                .padding(20)
                                                .background(Color.green.opacity(0.8))
                                                .cornerRadius(15)
                                                .transition(.scale)
                                        }
                                        Spacer()
                                    }
                                )
                        }
                    }
                }
                .padding(.horizontal)
                
                //cart list
                CartListView(cartManager: cartManager).frame(maxHeight: 150)
            
                //apriori recommendation
                RecommendationsSection(recommendations: cartManager.recommendations)
                
                //debug
                VStack(alignment: .leading, spacing: 5) {
                    Text("Verification Debug").font(.caption).fontWeight(.bold)
                    Text("Expected: \(cartManager.expectedItems.description)").font(.caption2).foregroundColor(.orange)
                    Text("Verified: \(cartManager.verifiedCart.description)").font(.caption2).foregroundColor(.green)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.gray.opacity(0.2))
                .cornerRadius(8)
                .padding(.horizontal)
                
//            } else {
//                VStack {
//                    Text("Scan this with your iPhone to pair").font(.headline)
//                    QRCodeView(dataString: connectionManager.cartID)
//                }
//            }
        }
        
        //onchange barcode scan
        .onChange(of: scannedCode) { oldValue, newValue in
            if !newValue.isEmpty {
                let result = cartManager.registerScan(barcode: newValue)
                switch result {
                case .matched:
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                        isScanningBarcode = false // Switch to rear camera
                    }
                default:
                    showInvalidAlert = true
                }
                scannedCode = ""
            }
        }
        
        //onchange success verified
        .onChange(of: cartManager.verificationSuccess) { oldValue, isSuccess in
            if isSuccess {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    isScanningBarcode = true
                    cartManager.verificationSuccess = false
                }
            }
        }
        
        //theft alert
        .alert("Security Alert", isPresented: $cartManager.showTheftAlert) {
            Button("OK", role: .cancel) {
                isScanningBarcode = true
            }
        } message: {
            Text(cartManager.alertMessage)
        }
        
        //barcode alert
        .alert("Barcode Not Found", isPresented: $showInvalidAlert) {
            Button("OK", role: .cancel) { }
        } message: {
            Text("This product is not in the database. Please scan a valid item.")
        }
        
        .onAppear {
            rearCamera.cartManager = cartManager
            cartManager.modelContext = modelContext
            DataService.seedDatabase(context: modelContext)
        }
    }
}

#Preview {
    ContentView()
        .modelContainer(for: [ProductDefinition.self, GroceryItem.self], inMemory: true)
}

#Preview {
    ContentView()
        .modelContainer(for: Item.self, inMemory: true)
}
