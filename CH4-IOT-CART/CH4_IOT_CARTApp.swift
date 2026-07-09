//
//  CH4_IOT_CARTApp.swift
//  CH4-IOT-CART
//
//  Created by kiki on 30/06/26.
//

import SwiftUI
import SwiftData

@main
struct CH4_IOT_CARTApp: App {
    @StateObject private var authModel = AuthModel()
    
    @AppStorage("appLanguage") var selectedLanguage: String = "English"
    
    let container: ModelContainer

    init() {
        do {
            container = try ModelContainer(for: GroceryItem.self, ShoppingListItem.self, Receipt.self)
        } catch {
            fatalError("Failed to initialize SwiftData container")
        }
    }

    var body: some Scene {
        WindowGroup {
            ContentView(modelContext: container.mainContext)
                .environmentObject(authModel)
                .modelContainer(container)
                .preferredColorScheme(.light)
                .environment(\.locale, Locale(identifier: selectedLanguage == "Bahasa Indonesia" ? "id" : "en"))
        }
    }
}
