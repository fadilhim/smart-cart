//
//  ContentView.swift
//  CH4-IOT-CART
//
//  Created by kiki on 30/06/26.
//

import SwiftUI
import SwiftData

struct ContentView: View {
    @EnvironmentObject var authModel: AuthModel
    
    var body: some View {
        Group {
            if authModel.isLoggedIn {
                HomeScreen()
            } else {
                LoginScreen()
            }
        }
        .animation(.easeInOut(duration: 0.3), value: authModel.isLoggedIn)
    }
}

#Preview {
    ContentView().environmentObject(AuthModel())
}
