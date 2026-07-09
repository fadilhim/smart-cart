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
    @EnvironmentObject var authModel: AuthModel
    
    @StateObject private var companion: CompanionClient
    
    @State private var selectedTab = 0
    
    init(modelContext: ModelContext) {
        _companion = StateObject(wrappedValue: CompanionClient(modelContext: modelContext))
    }
    
    var body: some View {
        Group {
//            if authModel.isLoggedIn {
//                TabView(selection: $selectedTab) {
//                    HomeScreen(companion: companion)
//                    .tabItem {
//                        Image(systemName: "cart.fill")
//                        Text("Shop")
//                    }
//                    .tag(0)
//                    
//                    ProfileScreen()
//                    .tabItem {
//                        Image(systemName: "person.fill")
//                        Text("Profile")
//                    }
//                    .tag(1)
//                }
//                .tint(Color(red: 0.15, green: 0.45, blue: 0.25))
                TabView(selection: $selectedTab) {
                    HomeScreenRev(companion: companion)
                    .tabItem {
                        Image(systemName: "cart.fill")
                        Text("My Cart")
                    }
                    .tag(0)
                    
                    ShoppingListRev(companion: companion)
                    .tabItem {
                        Image(systemName: "list.bullet.clipboard.fill")
                        Text("List")
                    }
                    .tag(1)
                }
                .tint(Color(red: 0.15, green: 0.45, blue: 0.25))
//            } else {
//                LoginScreen()
//            }
        }
        .animation(.easeInOut(duration: 0.3), value: authModel.isLoggedIn)
    }
}

#Preview {
    let config = ModelConfiguration(isStoredInMemoryOnly: true)
    let container = try! ModelContainer(for: GroceryItem.self, configurations: config)

    return ContentView(modelContext: container.mainContext)
        .environmentObject(AuthModel())
        .modelContainer(container)
}

//#Preview {
//    ContentView().environmentObject(AuthModel())
//}
