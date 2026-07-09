//
//  HomeScreen.swift
//  CH4-IOT-CART
//
//  Created by kiki on 06/07/26.
//

import SwiftUI
import SwiftData

struct HomeScreen: View {
    @ObservedObject var companion: CompanionClient
    
    @State private var navigateToScanner = false
    
    var body: some View {
        NavigationStack {
            ZStack {
                Color(red: 0.95, green: 0.97, blue: 0.95).ignoresSafeArea()
                
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 0) {
                            Text("easy")
                                .font(.system(size: 28, weight: .bold, design: .rounded))
                                .foregroundColor(Color(red: 0.15, green: 0.45, blue: 0.25))
                            Text("cart")
                                .font(.system(size: 28, weight: .bold, design: .rounded))
                                .foregroundColor(Color(red: 0.95, green: 0.55, blue: 0.15))
                        }
                        
                        Text("Shop")
                            .font(.largeTitle)
                            .fontWeight(.bold)
                            .foregroundColor(.black)
                            .padding(.top, 4)
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 20)
                    
                    ScrollView {
                        VStack(alignment: .leading, spacing: 24) {
                            VStack(alignment: .leading, spacing: 12) {
                                HStack(spacing: 8) {
                                    Image(systemName: companion.isConnected ? "link" : "cart.fill")
                                        .font(.body)
                                        .fontWeight(.bold)
                                        .foregroundColor(.black)
                                    Text(companion.isConnected ? "Connected to your cart" : "Start pairing with your cart")
                                        .font(.body)
                                        .fontWeight(.bold)
                                        .foregroundColor(.black)
//                                    Image(systemName: "cart.fill")
//                                        .font(.body)
//                                        .fontWeight(.bold)
//                                        .foregroundColor(.black)
//                                    Text("Start pairing with your cart")
//                                        .font(.body)
//                                        .fontWeight(.bold)
//                                        .foregroundColor(.black)
                                }
                                
                                if companion.isConnected {
                                    Button(action: {
                                        companion.disconnect()
                                    }) {
                                        ZStack {
                                            Image("WavePattern")
                                                .resizable()
                                                .aspectRatio(contentMode: .fill)
                                                .frame(height: 80)
                                                .clipped()
                                                .opacity(0.15)
                                            
                                            HStack(spacing: 12) {
                                                Image(systemName: "xmark.circle.fill")
                                                    .font(.system(size: 40, weight: .medium))
                                                    .foregroundColor(.white)
                                                
                                                Text("Disconnect Cart")
                                                    .font(.system(size: 20, weight: .semibold))
                                                    .foregroundColor(.white)
                                            }
                                        }
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 80)
                                        .background(
                                            RoundedRectangle(cornerRadius: 16)
                                                .fill(
                                                    LinearGradient(
                                                        gradient: Gradient(colors: [
                                                            Color(red: 0.8, green: 0.2, blue: 0.2),
                                                            Color(red: 0.6, green: 0.1, blue: 0.1)
                                                        ]),
                                                        startPoint: .leading,
                                                        endPoint: .trailing
                                                    )
                                                )
                                        )
                                        .shadow(color: Color.black.opacity(0.2), radius: 8, x: 0, y: 4)
                                    }
                                }else{
                                    // Scan Button
                                    Button(action: {
                                        navigateToScanner = true
                                    }) {
                                        ZStack {
                                            Image("WavePattern")
                                                .resizable()
                                                .aspectRatio(contentMode: .fill)
                                                .frame(height: 80)
                                                .clipped()
                                                .opacity(0.15)
                                            
                                            HStack(spacing: 12) {
                                                Image(systemName: "qrcode.viewfinder")
                                                    .font(.system(size: 40, weight: .medium))
                                                    .foregroundColor(.white)
                                                
                                                Text("Scan Cart to Start")
                                                    .font(.system(size: 20, weight: .semibold))
                                                    .foregroundColor(.white)
                                            }
                                        }
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 80)
                                        .background(
                                            RoundedRectangle(cornerRadius: 16)
                                                .fill(
                                                    LinearGradient(
                                                        gradient: Gradient(colors: [
                                                            Color(red: 0.15, green: 0.45, blue: 0.25),
                                                            Color(red: 0.1, green: 0.35, blue: 0.2)
                                                        ]),
                                                        startPoint: .leading,
                                                        endPoint: .trailing
                                                    )
                                                )
                                        )
                                        .shadow(color: Color.black.opacity(0.2), radius: 8, x: 0, y: 4)
                                    }
                                }
                            }
                            
                            ShoppingListPreview(companion: companion)
                                .padding(.top, 8)
                        }
                        .padding(.horizontal, 20)
                        .padding(.top, 30)
                        .padding(.bottom, 40)
                    }
                }
            }
            .navigationDestination(isPresented: $navigateToScanner) {
                QRScannerView(companion: companion)
            }
        }
        
    }
}

#Preview {
    let config = ModelConfiguration(isStoredInMemoryOnly: true)
    let container = try! ModelContainer(for: GroceryItem.self, configurations: config)
    
    let mockCompanion = CompanionClient(modelContext: container.mainContext)
    
    return HomeScreen(companion: mockCompanion)
        .modelContainer(container)
}
