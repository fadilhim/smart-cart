//
//  CompanionCartListView.swift
//  CH4-IOT-CART
//
//  Created by kiki on 01/07/26.
//

import SwiftUI
import SharedLogic
import SwiftData

struct CompanionCartListView: View {
    @Query(sort: \GroceryItem.dateAdded, order: .reverse) private var items: [GroceryItem]
    
    var body: some View {
        List(items) { item in
            HStack {
                Text(item.name)
                Spacer()
                Text("$\(item.price, specifier: "%.2f")")
            }
        }
    }
}
