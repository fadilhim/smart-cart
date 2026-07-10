//
//  QRCodeScreen.swift
//  CH4-IOT-CART
//
//  Created by kiki on 06/07/26.
//

import SwiftUI

struct QRCodeScreen: View {
    @EnvironmentObject private var connectionManager: CartServer
    
    @State private var showGuestConfirmation = false
    
    var body: some View {
        ZStack {
            //bg color
            Color(red: 0.1, green: 0.35, blue: 0.15)
            .ignoresSafeArea()
            
            //bg pattern
            Image("WavePattern2")
            .resizable()
            .opacity(0.1)
            .ignoresSafeArea()
            
            VStack(spacing: 0) {
                //logo
                HStack {
                    HStack(spacing: 4) {
                        Text("easy")
                            .font(.system(size: 24, weight: .bold, design: .rounded))
                            .foregroundColor(.white)
                        Text("cart")
                            .font(.system(size: 24, weight: .bold, design: .rounded))
                            .foregroundColor(.orange)
                    }
                    Spacer()
                }
                .padding(.horizontal, 40)
                .padding(.top, 30)
                
                Spacer()
                
                //content
                VStack(spacing: 30) {
                    //title
                    Text("title.welcome")
                    .font(.system(size: 32, weight: .semibold, design: .rounded))
                    .foregroundColor(.white)
                    .multilineTextAlignment(.center)
                    
                    //subtitle
                    Text("Scan barcode here to connect your phone")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundColor(.white.opacity(0.8))
                    .multilineTextAlignment(.center)
                    
                    //QR
                    QRCodeView(dataString: connectionManager.cartID)
                        .background(Color.white)
                        .cornerRadius(12)
                        .shadow(color: .black.opacity(0.3), radius: 20, x: 0, y: 10)
                    
                    //text or
                    Text("or")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundColor(.white.opacity(0.7))
                    
                    //guest button
                    Button(action: {
                        showGuestConfirmation = true
                    }) {
                        Text("Continue as Guest")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(width: 280, height: 50)
                            .background(
                                Capsule()
                                    .fill(Color(red: 0.15, green: 0.4, blue: 0.2))
                            )
                            .overlay(
                                Capsule()
                                    .stroke(Color.white.opacity(0.2), lineWidth: 1)
                            )
                            .shadow(color: .black.opacity(0.2), radius: 8, x: 0, y: 4)
                    }
                }
                .padding(.horizontal, 40)
                
                Spacer()
            }
        }
        .alert("Guest Mode", isPresented: $showGuestConfirmation) {
            Button("Cancel", role: .cancel) { }
            Button("Continue") {
                connectionManager.enterGuestMode()
            }
        } message: {
            Text("You will continue in guest mode without connecting to a phone.")
        }
    }
}

#Preview {
    QRCodeScreen().environmentObject(CartServer())
}
