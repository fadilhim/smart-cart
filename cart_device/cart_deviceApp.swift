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
    
    @AppStorage("appLanguage") var selectedLanguage: String = "English"
    
    init() {
        do {
            container = try ModelContainer(
                for: GroceryItem.self,
                ProductDefinition.self,
                ShoppingListItem.self,
                CartSession.self,
                PersistedCartLine.self,
                PersistedCommandReceipt.self,
                PersistedVerificationOutcome.self
            )
        } catch {
            fatalError("Failed to initialize SwiftData container")
        }
    }
    
    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(\.locale, Locale(identifier: selectedLanguage == "Bahasa Indonesia" ? "id" : "en"))
        }
        .modelContainer(container)
    }
}
