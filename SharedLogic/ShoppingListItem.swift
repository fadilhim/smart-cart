//
//  ShoppingListItem.swift
//  CH4-IOT-CART
//
//  Created by kiki on 08/07/26.
//

import SwiftData
import Foundation

@Model
final class ShoppingListItem {
    var name: String
    var createdAt: Date
    
    init(name: String, createdAt: Date = Date()) {
        self.name = name
        self.createdAt = createdAt
    }
}
