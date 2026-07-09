//
//  ContentView.swift
//  cart_device
//
//  Created by kiki on 30/06/26.
//

import SwiftUI
import SwiftData

import SwiftUI
import SwiftData

struct ContentView: View {
    @StateObject private var connectionManager = CartServer()
    
    var body: some View {
        Group {
            if connectionManager.isConnected {
                HomeScreen()
                    .environmentObject(connectionManager)
            } else {
                QRCodeScreen()
                    .environmentObject(connectionManager)
            }
        }
    }
}

#Preview {
    ContentView()
}
