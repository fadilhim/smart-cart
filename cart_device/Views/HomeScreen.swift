//
//  HomeScreen.swift
//  CH4-IOT-CART
//
//  Created by kiki on 06/07/26.
//

import SwiftUI

struct HomeScreen: View {
    @EnvironmentObject private var connectionManager: CartServer
    
    var body: some View {
        ZStack {
            Color(red: 0.1, green: 0.35, blue: 0.15)
                .ignoresSafeArea()
            
            VStack(spacing: 30) {
                Spacer()
                
                // Show different title based on mode
                if connectionManager.isGuestMode {
                    Text("Guest Mode 🛒")
                        .font(.system(size: 32, weight: .bold, design: .rounded))
                        .foregroundColor(.white)
                } else {
                    Text("Connected! 🛒")
                        .font(.system(size: 32, weight: .bold, design: .rounded))
                        .foregroundColor(.white)
                }
                
                Text("Cart ID: \(connectionManager.cartID)")
                    .font(.system(size: 16))
                    .foregroundColor(.white.opacity(0.8))
                
                // Show connection status
                if connectionManager.isGuestMode {
                    Text("Status: Guest Mode (No phone connected)")
                        .foregroundColor(.orange)
                } else {
                    Text("Status: Connected to Phone ✓")
                        .foregroundColor(.green)
                }
                
                Spacer()
                
                Button(action: {
                    connectionManager.disconnect()  // 👈 Use disconnect method
                }) {
                    Text("Disconnect / Logout")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(width: 280, height: 50)
                        .background(Capsule().fill(Color.red.opacity(0.8)))
                }
                .padding(.bottom, 40)
            }
        }
    }
}

#Preview {
    HomeScreen()
        .environmentObject(CartServer())
}
