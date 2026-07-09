//
//  ProfileScreen.swift
//  CH4-IOT-CART
//
//  Created by kiki on 07/07/26.
//

import SwiftUI

struct ProfileScreen: View {
    @EnvironmentObject var authModel: AuthModel
    @State private var isEnglish = true
    
    @State private var navigateToReceipts = false
    
    var body: some View {
        NavigationStack {
            ZStack {
                Color(red: 0.95, green: 0.97, blue: 0.95).ignoresSafeArea()
                
                VStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 4) {
                            Text("easy")
                                .font(.system(size: 20, weight: .bold, design: .rounded))
                                .foregroundColor(Color(red: 0.15, green: 0.45, blue: 0.25))
                            Text("cart")
                                .font(.system(size: 20, weight: .bold, design: .rounded))
                                .foregroundColor(Color(red: 0.95, green: 0.55, blue: 0.15))
                        }
                        .padding(.top, 20)
                        
                        Text("Profile")
                            .font(.system(size: 32, weight: .bold))
                            .foregroundColor(.black)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
                    
                    // Profile Info Card
                    VStack(spacing: 16) {
                        HStack(spacing: 16) {
                            // Profile Picture
                            ZStack {
                                Circle()
                                    .fill(Color.gray.opacity(0.2))
                                    .frame(width: 70, height: 70)
                                
                                Image(systemName: "person.fill")
                                    .font(.system(size: 35))
                                    .foregroundColor(Color(red: 0.15, green: 0.45, blue: 0.25))
                            }
                            
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Fadil Himawan")
                                    .font(.system(size: 20, weight: .semibold))
                                    .foregroundColor(.black)
                            }
                            
                            Spacer()
                            
                            Button(action: {
                                // Edit profile action
                            }) {
                                Image(systemName: "pencil.circle.fill")
                                    .font(.system(size: 28))
                                    .foregroundColor(Color(red: 0.15, green: 0.45, blue: 0.25))
                            }
                        }
                        .padding(.horizontal, 20)
                        .padding(.top, 24)
                    }
                    
                    ScrollView {
                        VStack(spacing: 20) {
                            
                            // App Preferences Section
                            VStack(alignment: .leading, spacing: 12) {
                                //receipt
                                Button(action: {
                                    navigateToReceipts = true
                                }) {
                                    HStack {
                                        HStack(spacing: 12) {
                                            Image(systemName: "receipt")
                                                .font(.system(size: 20))
                                                .foregroundColor(Color(red: 0.15, green: 0.45, blue: 0.25))
                                            
                                            Text("My Receipts")
                                                .font(.system(size: 16, weight: .medium))
                                                .foregroundColor(.black)
                                        }
                                        
                                        Spacer()
                                        
                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 14, weight: .semibold))
                                            .foregroundColor(.gray)
                                    }
                                    .padding(.horizontal, 20)
                                    .padding(.vertical, 16)
                                    .background(Color.white)
                                    .cornerRadius(12)
                                    .shadow(color: Color.black.opacity(0.05), radius: 5, x: 0, y: 2)
                                }
                                .padding(.horizontal, 20)
                                
                                //language
                                Button(action: {
                                    withAnimation {
                                        isEnglish.toggle()
                                    }
                                }) {
                                    HStack {
                                        HStack(spacing: 12) {
                                            Image(systemName: "globe")
                                                .font(.system(size: 20))
                                                .foregroundColor(Color(red: 0.15, green: 0.45, blue: 0.25))
                                            
                                            Text("Language")
                                                .font(.system(size: 16, weight: .medium))
                                                .foregroundColor(.black)
                                        }
                                        
                                        Spacer()
                                        
                                        Text(isEnglish ? "EN" : "ID")
                                            .font(.system(size: 14, weight: .semibold))
                                            .foregroundColor(.gray)
                                        
                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 14, weight: .semibold))
                                            .foregroundColor(.gray)
                                    }
                                    .padding(.horizontal, 20)
                                    .padding(.vertical, 16)
                                    .background(Color.white)
                                    .cornerRadius(12)
                                    .shadow(color: Color.black.opacity(0.05), radius: 5, x: 0, y: 2)
                                }
                                .padding(.horizontal, 20)
                                
                                //privacy policy
                                Button(action: {
                                    // Navigate to privacy policy
                                }) {
                                    HStack {
                                        HStack(spacing: 12) {
                                            Image(systemName: "lock.shield")
                                                .font(.system(size: 20))
                                                .foregroundColor(Color(red: 0.15, green: 0.45, blue: 0.25))
                                            
                                            Text("Privacy Policy")
                                                .font(.system(size: 16, weight: .medium))
                                                .foregroundColor(.black)
                                        }
                                        
                                        Spacer()
                                        
                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 14, weight: .semibold))
                                            .foregroundColor(.gray)
                                    }
                                    .padding(.horizontal, 20)
                                    .padding(.vertical, 16)
                                    .background(Color.white)
                                    .cornerRadius(12)
                                    .shadow(color: Color.black.opacity(0.05), radius: 5, x: 0, y: 2)
                                }
                                .padding(.horizontal, 20)
                                
                                //logout
                                Button(action: {
                                    authModel.logout()
                                }) {
                                    HStack {
                                        HStack(spacing: 12) {
                                            Image(systemName: "rectangle.portrait.and.arrow.right")
                                                .font(.system(size: 20))
                                                .foregroundColor(Color(red: 0.85, green: 0.35, blue: 0.35))
                                            
                                            Text("Log out")
                                                .font(.system(size: 16, weight: .medium))
                                                .foregroundColor(Color(red: 0.85, green: 0.35, blue: 0.35))
                                        }
                                        
                                        Spacer()
                                    }
                                    .padding(.horizontal, 20)
                                    .padding(.vertical, 16)
                                    .background(Color.white)
                                    .cornerRadius(12)
                                    .shadow(color: Color.black.opacity(0.05), radius: 5, x: 0, y: 2)
                                }
                                .padding(.horizontal, 20)
                            }
                        }
                        .padding(.top, 10)
                        .navigationDestination(isPresented: $navigateToReceipts) {
                            ReceiptListView()
                        }
                    }
                }
            }
        }
        
    }
}

#Preview {
    ProfileScreen()
        .environmentObject(AuthModel())
}
