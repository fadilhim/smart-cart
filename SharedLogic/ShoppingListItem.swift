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
    var isCollected: Bool
    
    init(name: String, createdAt: Date = Date(), isCollected: Bool = false) {
        self.name = name
        self.createdAt = createdAt
        self.isCollected = isCollected
    }
}
