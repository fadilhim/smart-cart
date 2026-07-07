//
//  AuthModel.swift
//  CH4-IOT-CART
//
//  Created by kiki on 06/07/26.
//

import SwiftUI
import Combine

class AuthModel: ObservableObject {
    @Published var isLoggedIn: Bool = false
    @Published var emailOrPhone: String = ""
    @Published var showError: Bool = false
    @Published var errorMessage: String = ""
    
    func login() {
        if emailOrPhone.trimmingCharacters(in: .whitespaces).isEmpty {
            errorMessage = "Please enter your phone number or email"
            showError = true
            return
        }
        withAnimation(.easeInOut(duration: 0.3)) {
            isLoggedIn = true
        }
    }
    
    func loginWithGoogle() {
        withAnimation(.easeInOut(duration: 0.3)) {
            isLoggedIn = true
        }
    }
    
    func loginWithApple() {
        withAnimation(.easeInOut(duration: 0.3)) {
            isLoggedIn = true
        }
    }
    
    func logout() {
        emailOrPhone = ""
        withAnimation(.easeInOut(duration: 0.3)) {
            isLoggedIn = false
        }
    }
}
