//
//  CartMessage.swift
//  SharedLogic
//
//  Created by kiki on 30/06/26.
//

import Foundation

public enum CartAction: String, Codable {
    case addItem
    case removeItem
    case clearCart
}

public struct CartPacket: Codable {
    public let action: CartAction
    public let item: GroceryItem
    
    public init(action: CartAction, item: GroceryItem) {
        self.action = action
        self.item = item
    }
}
