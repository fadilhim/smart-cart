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
    let container: ModelContainer

    init() {
        do {
            container = try ModelContainer(for: GroceryItem.self)
        } catch {
            fatalError("Failed to initialize SwiftData container")
        }
    }

    var body: some Scene {
//        WindowGroup {
//            ContentViewTemp(modelContext: container.mainContext)
//                .modelContainer(container)
//        }
        WindowGroup {
            ContentView(modelContext: container.mainContext)
                .environmentObject(authModel)
                .modelContainer(container)
        }
    }
}
