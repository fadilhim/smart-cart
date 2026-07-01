//
//  ContentView.swift
//  CH4-IOT-CART
//
//  Created by kiki on 30/06/26.
//

import SwiftUI
import SwiftData

struct ContentView: View {
    @Environment(\.modelContext) private var modelContext
    
    var body: some View {
        NavigationStack {
            QRScannerView(modelContext: modelContext)
        }
    }
}

#Preview {
    ContentView()
}
