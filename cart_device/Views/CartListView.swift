//
//  CartListView.swift
//  CH4-IOT-CART
//
//  Created by kiki on 01/07/26.
//

import SwiftUI
import SwiftData
import SharedLogic

struct CartListView: View {
    @Query(sort: \GroceryItem.dateAdded, order: .reverse) private var items: [GroceryItem]
    
    var body: some View {
        List(items) { item in
            HStack {
                Text(item.name)
                Spacer()
                Text("$\(item.price, specifier: "%.2f")")
            }
        }
        .navigationTitle("Shopping Cart")
    }
}
