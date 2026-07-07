//
//  LoginScreen.swift
//  CH4-IOT-CART
//
//  Created by kiki on 06/07/26.
//

import SwiftUI

struct LoginScreen: View {
    @EnvironmentObject var authModel: AuthModel
    @FocusState private var isTextFieldFocused: Bool
    
    var body: some View {
        ZStack {
            Color.white.ignoresSafeArea()
            
            VStack(spacing: 0) {
                Spacer().frame(height: 60)
                
                // Logo
                HStack(spacing: 0) {
                    Text("easy")
                        .font(.system(size: 36, weight: .bold, design: .rounded))
                        .foregroundColor(Color(red: 0.15, green: 0.45, blue: 0.25))
                    Text("cart")
                        .font(.system(size: 36, weight: .bold, design: .rounded))
                        .foregroundColor(Color(red: 0.95, green: 0.55, blue: 0.15))
                }
                
                Spacer().frame(height: 100)
                
                // Title
                Text("Log in or sign up")
                    .font(.system(size: 26, weight: .bold))
                    .foregroundColor(.black)
                
                Spacer().frame(height: 40)
                
                // Input Field
                TextField("Phone number or email", text: $authModel.emailOrPhone)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled(true)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 16)
                    .background(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(Color.gray.opacity(0.3), lineWidth: 1)
                            .background(Color.white)
                    )
                    .focused($isTextFieldFocused)
                    .padding(.horizontal, 30)
                
                Spacer().frame(height: 20)
                
                // Button
                Button(action: {
                    isTextFieldFocused = false
                    authModel.login()
                }) {
                    Text("Continue")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 56)
                        .background(
                            RoundedRectangle(cornerRadius: 28)
                                .fill(Color(red: 0.55, green: 0.72, blue: 0.62))
                        )
                        .shadow(color: Color.black.opacity(0.1), radius: 8, x: 0, y: 4)
                }
                .padding(.horizontal, 30)
                
                Spacer().frame(height: 30)
                
                // devider
                HStack {
                    Rectangle()
                        .fill(Color.gray.opacity(0.2))
                        .frame(height: 1)
                    Text("or")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundColor(.gray)
                        .padding(.horizontal, 12)
                    Rectangle()
                        .fill(Color.gray.opacity(0.2))
                        .frame(height: 1)
                }
                .padding(.horizontal, 30)
                
                Spacer().frame(height: 24)
                
                // other login option
                HStack(spacing: 20) {
                    // Google
                    Button(action: {
                        authModel.loginWithGoogle()
                    }) {
                        Image(systemName: "g.circle.fill")
                            .resizable()
                            .scaledToFit()
                            .frame(width: 32, height: 32)
                            .foregroundStyle(
                                LinearGradient(
                                    colors: [.blue, .red, .yellow, .green],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 60, height: 60)
                            .background(
                                RoundedRectangle(cornerRadius: 16)
                                    .stroke(Color.gray.opacity(0.3), lineWidth: 1)
                                    .background(Color.white)
                            )
                    }
                    
                    // Apple
                    Button(action: {
                        authModel.loginWithApple()
                    }) {
                        Image(systemName: "apple.logo")
                            .resizable()
                            .scaledToFit()
                            .frame(width: 28, height: 28)
                            .foregroundColor(.black)
                            .frame(width: 60, height: 60)
                            .background(
                                RoundedRectangle(cornerRadius: 16)
                                    .stroke(Color.gray.opacity(0.3), lineWidth: 1)
                                    .background(Color.white)
                            )
                    }
                }
                
                Spacer()
            }
        }
        .alert("Error", isPresented: $authModel.showError) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(authModel.errorMessage)
        }
    }
}
