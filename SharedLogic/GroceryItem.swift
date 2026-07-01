//
//  GroceryItem.swift
//  CH4-IOT-CART
//
//  Created by kiki on 30/06/26.
//

import Foundation
import SwiftData

@Model
public final class GroceryItem: Codable, Identifiable {
    @Attribute(.unique)
    public var id: UUID
        
    public var name: String
    public var price: Double
    public var quantity: Int
    public var dateAdded: Date
    
    public init(name: String, price: Double, quantity: Int = 1) {
        self.id = UUID()
        self.name = name
        self.price = price
        self.quantity = quantity
        self.dateAdded = Date()
    }
    
    public enum CodingKeys: CodingKey {
        case id, name, price, quantity, dateAdded
    }
    
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        price = try container.decode(Double.self, forKey: .price)
        quantity = try container.decode(Int.self, forKey: .quantity)
        dateAdded = try container.decode(Date.self, forKey: .dateAdded)
    }
    
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(price, forKey: .price)
        try container.encode(quantity, forKey: .quantity)
        try container.encode(dateAdded, forKey: .dateAdded)
    }
}
