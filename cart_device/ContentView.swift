//
//  ContentView.swift
//  cart_device
//
//  Created by kiki on 30/06/26.
//

import SwiftUI
import SwiftData

struct ContentView: View {
    @Environment(\.modelContext) private var modelContext
    
    @StateObject private var connectionManager = CartServer()
    
    @AppStorage("cart_device_id") var cartID: String = UUID().uuidString

    var body: some View {
        VStack {
            if connectionManager.isConnected {
                
            } else {
                VStack {
                    Text("Scan this with your iPhone to pair")
                        .font(.headline)
                    
                    QRCodeView(dataString: cartID)
                }
            }
        }
    }
}

#Preview {
    ContentView()
        .modelContainer(for: Item.self, inMemory: true)
}
