//
//  Receipt.swift
//  CH4-IOT-CART
//
//  Created by kiki on 07/07/26.
//

import Foundation
import SwiftData

@Model
public final class Receipt: Identifiable {
    public var id: UUID
    public var items: [GroceryItem]
    public var totalAmount: Double
    public var transactionDate: Date
    public var transactionId: String
    
    public init(items: [GroceryItem], totalAmount: Double) {
        self.id = UUID()
        self.items = items
        self.totalAmount = totalAmount
        self.transactionDate = Date()
        self.transactionId = UUID().uuidString
    }
    
    public enum CodingKeys: String, CodingKey {
        case id, items, totalAmount, transactionDate, transactionId
    }
    
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        items = try container.decode([GroceryItem].self, forKey: .items)
        totalAmount = try container.decode(Double.self, forKey: .totalAmount)
        transactionDate = try container.decode(Date.self, forKey: .transactionDate)
        transactionId = try container.decode(String.self, forKey: .transactionId)
    }
    
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(items, forKey: .items)
        try container.encode(totalAmount, forKey: .totalAmount)
        try container.encode(transactionDate, forKey: .transactionDate)
        try container.encode(transactionId, forKey: .transactionId)
    }
}
