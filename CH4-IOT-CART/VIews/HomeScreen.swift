//
//  HomeScreen.swift
//  CH4-IOT-CART
//
//  Created by kiki on 06/07/26.
//

import SwiftUI

struct HomeScreen: View {
    @EnvironmentObject var authModel: AuthModel
    
    var body: some View {
        ZStack {
            Color(red: 0.95, green: 0.97, blue: 0.95).ignoresSafeArea()
            
            VStack(spacing: 30) {
                Spacer()
                
                // Logo
                HStack(spacing: 0) {
                    Text("easy")
                        .font(.system(size: 40, weight: .bold, design: .rounded))
                        .foregroundColor(Color(red: 0.15, green: 0.45, blue: 0.25))
                    Text("cart")
                        .font(.system(size: 40, weight: .bold, design: .rounded))
                        .foregroundColor(Color(red: 0.95, green: 0.55, blue: 0.15))
                }
                
                Text("Welcome to EasyCart!")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundColor(.black)
                
                Text("You are successfully logged in.")
                    .font(.system(size: 16))
                    .foregroundColor(.gray)
                
                Spacer()
                
                // Logout
                Button(action: {
                    authModel.logout()
                }) {
                    Text("Log Out")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 56)
                        .background(
                            RoundedRectangle(cornerRadius: 28)
                                .fill(Color.red.opacity(0.8))
                        )
                }
                .padding(.horizontal, 30)
                .padding(.bottom, 40)
            }
        }
    }
}
