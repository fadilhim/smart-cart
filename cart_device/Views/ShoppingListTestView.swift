//
//  ShoppingListTestView.swift
//  cart_device (Tablet)
//

import SwiftUI
import SwiftData

struct ShoppingListTestView: View {
    // @Query automatically fetches and watches the SwiftData database for changes
    @Query(sort: \ShoppingListItem.createdAt) var items: [ShoppingListItem]
    
    var body: some View {
        NavigationStack {
            List(items) { item in
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.name)
                        .font(.headline)
                    
                    Text("Created: \(item.createdAt.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption)
                        .foregroundColor(.gray)
                    
                    Text(item.isCollected ? "✅ Collected" : "⏳ Not Collected")
                        .font(.caption)
                        .foregroundColor(item.isCollected ? .green : .orange)
                }
                .padding(.vertical, 4)
            }
            .navigationTitle("Shopping List Test")
            .overlay {
                if items.isEmpty {
                    ContentUnavailableView("No Items Yet", systemImage: "cart", description: Text("Scan a QR code from the phone to populate the list."))
                }
            }
        }
    }
}
