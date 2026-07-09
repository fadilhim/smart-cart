//
//  ProfileScreen.swift
//  CH4-IOT-CART
//
//  Created by kiki on 07/07/26.
//

import SwiftUI

struct ProfileScreen: View {
    @EnvironmentObject var authModel: AuthModel
    
    var body: some View {
        ZStack {
            Color(red: 0.95, green: 0.97, blue: 0.95).ignoresSafeArea()
            
            VStack(spacing: 30) {
                Spacer()
                
                Image(systemName: "person.circle.fill")
                    .font(.system(size: 100))
                    .foregroundColor(Color(red: 0.15, green: 0.45, blue: 0.25))
                
                Text("Profile")
                    .font(.system(size: 28, weight: .bold))
                
                Text("User settings and information")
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

#Preview {
    ProfileScreen()
}
