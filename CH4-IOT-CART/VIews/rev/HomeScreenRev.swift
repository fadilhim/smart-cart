//
//  HomeScreenRev.swift
//  CH4-IOT-CART
//
//  Created by kiki on 09/07/26.
//

import SwiftUI
import SwiftData

struct HomeScreenRev: View {
    @ObservedObject var companion: CompanionClient
    
    @State private var navigateToScanner = false
    @State private var selectedLanguage: String = "English"
    @State private var showDisconnectAlert = false
        
    let languages = ["English", "Bahasa Indonesia"]
    
    var body: some View {
        NavigationStack {
            ZStack {
                Color(red: 0.95, green: 0.97, blue: 0.95).ignoresSafeArea()
                
                VStack(alignment: .leading, spacing: 0) {
                    HStack() {
                        Image("Logo")
                            .resizable()
                            .frame(width: 188, height: 42.3)
                            .padding(.bottom, 10)
                        
                        Spacer()
                        
                        Menu {
                            ForEach(languages, id: \.self) { language in
                                Button(action: {
                                    selectedLanguage = language
                                    changeAppLanguage(to: language)
                                }) {
                                    HStack {
                                        Text(language)
                                        if selectedLanguage == language {
                                            Image(systemName: "checkmark")
                                        }
                                    }
                                }
                            }
                        } label: {
                            Image(systemName: "globe")
                                .font(.system(size: 24, weight: .medium))
                                .foregroundColor(.primary)
                                .frame(width: 44, height: 44)
                                .background(Color.gray.opacity(0.1))
                                .clipShape(Circle())
                        }
                        .padding(.bottom, 10)
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 20)
                    
                    Spacer()
                    
                    if companion.isConnected {
                        Image("TrolleyScreen")
                            .resizable()
                            .frame(width: 402, height: 281)
                            .padding(.bottom, 10)
                    } else {
                        Image("Trolley")
                            .resizable()
                            .frame(width: 402, height: 281)
                            .padding(.bottom, 10)
                    }
                    
                    VStack(alignment: .leading, spacing: 0) {
                        if companion.isConnected {
                            Text("Connected to")
                                .font(.title3)
                                .bold( )
                            
                            Text("Cart #67")
                                .font(.largeTitle)
                                .bold()
                                .foregroundColor(.primaryGreen)
                            
                            Text("Your list is synced! You can pocket your phone and enjoy shopping.")
                                .font(.title3)
                                .foregroundColor(.secondary)
                        }else{
                            Text("Ready To Shop?")
                                .font(.largeTitle)
                                .bold()
                            
                            Text("Sync your shopping list to a smart cart to track items as you shop.")
                                .font(.title3)
                                .foregroundColor(.secondary)
                        }
                    }
                    .padding(.top, 20)
                    .padding(.horizontal, 20)
                    
                    Spacer()
                    
                    VStack(alignment: .leading, spacing: 24) {
                        if companion.isConnected {
                            Button(action: {
//                                companion.disconnect()
                                showDisconnectAlert = true
                            }) {
                                ZStack {
                                    Image("WavePattern")
                                        .resizable()
                                        .aspectRatio(contentMode: .fill)
                                        .frame(height: 70)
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
                                .frame(height: 70)
                                .background(
                                    RoundedRectangle(cornerRadius: 20)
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
                            .alert("Disconnect Cart?", isPresented: $showDisconnectAlert) {
                                Button("Disconnect", role: .destructive) {
                                    companion.disconnect()
                                }
                                Button("Cancel", role: .cancel) { }
                            } message: {
                                Text("Disconnecting will clear all items from this session. You can't undo this action.")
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
                                        .frame(height: 70)
                                        .clipped()
                                        .opacity(0.15)
                                    
                                    HStack(spacing: 12) {
                                        Image(systemName: "qrcode.viewfinder")
                                            .font(.system(size: 40, weight: .medium))
                                            .foregroundColor(.white)
                                        
                                        Text("Start Pairing")
                                            .font(.system(size: 20, weight: .semibold))
                                            .foregroundColor(.white)
                                    }
                                }
                                .frame(maxWidth: .infinity)
                                .frame(height: 70)
                                .background(
                                    RoundedRectangle(cornerRadius: 20)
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
                    .padding(.horizontal, 20)
                    .padding(.top, 30)
                    .padding(.bottom, 40)
                    
                    Spacer()
                    
                }
                
            }
            .navigationDestination(isPresented: $navigateToScanner) {
                QRScannerView(companion: companion)
            }
        }
    }
    
    private func changeAppLanguage(to language: String) {
        print("Language changed to: \(language)")
        
        UserDefaults.standard.set(language, forKey: "appLanguage")
    }
}

#Preview {
    let config = ModelConfiguration(isStoredInMemoryOnly: true)
    let container = try! ModelContainer(for: GroceryItem.self, configurations: config)
    
    let mockCompanion = CompanionClient(modelContext: container.mainContext)
    
    return HomeScreenRev(companion: mockCompanion)
        .modelContainer(container)
}
