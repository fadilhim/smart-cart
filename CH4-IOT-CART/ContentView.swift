//
//  ContentView.swift
//  CH4-IOT-CART
//
//  Created by kiki on 30/06/26.
//

import SwiftUI
import SwiftData
import SharedLogic

struct ContentView: View {
    @Environment(\.modelContext) private var modelContext
    @StateObject private var companion: CompanionClient
    
    public init(modelContext: ModelContext) {
        _companion = StateObject(wrappedValue: CompanionClient(modelContext: modelContext))
    }
    
    var body: some View {
        NavigationStack {
            if companion.isConnected {
                CompanionCartListView()
                    .navigationTitle("Connected Cart")
            } else {
                QRScannerView(modelContext: modelContext)
            }
        }
    }
}

#Preview {
    let config = ModelConfiguration(isStoredInMemoryOnly: true)
    let container = try! ModelContainer(for: GroceryItem.self, configurations: config)
    
    return ContentView(modelContext: container.mainContext)
        .modelContainer(container)
}
