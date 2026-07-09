//
//  cart_deviceApp.swift
//  cart_device
//
//  Created by kiki on 30/06/26.
//

import SwiftUI
import SwiftData

@main
struct cart_deviceApp: App {
    var container: ModelContainer
    
    init() {
        do {
            container = try ModelContainer(for: GroceryItem.self, ProductDefinition.self, ShoppingListItem.self)
        } catch {
            fatalError("Failed to initialize SwiftData container")
        }
    }
    
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .modelContainer(container)
    }
}
