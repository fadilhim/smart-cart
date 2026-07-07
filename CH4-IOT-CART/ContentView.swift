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
    @State private var selectedTab = 0
    
    var body: some View {
        Group {
            if authModel.isLoggedIn {
                TabView(selection: $selectedTab) {
                    HomeScreen()
                    .tabItem {
                        Image(systemName: "cart.fill")
                        Text("Shop")
                    }
                    .tag(0)
                    
                    ProfileScreen()
                    .tabItem {
                        Image(systemName: "person.fill")
                        Text("Profile")
                    }
                    .tag(1)
                }
                .tint(Color(red: 0.15, green: 0.45, blue: 0.25))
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
