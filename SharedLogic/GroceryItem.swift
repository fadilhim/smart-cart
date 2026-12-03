//
//  GroceryItem.swift
//  CH4-IOT-CART
//
//  Created by kiki on 30/06/26.
//

import Foundation
import SwiftData

/// A cart row as the views read it. This is a **projection**: `CartCommandService` rewrites it from the
/// authoritative cart after every applied command, and nothing else in the app writes it. Views may read
/// it (`@Query`, totals, promos) and score against it, but a cart change must go through a `CartCommand`.
@Model
public final class GroceryItem: Codable, Identifiable {
    @Attribute(.unique)
    public var id: UUID

    /// The catalog barcode this row projects. The projection matches rows by barcode, so a row survives a
    /// rename. `nil` only for rows written before the projection existed, which the next command drops.
    public var barcode: String?

    public var name: String
    public var price: Double
    public var quantity: Int
    public var dateAdded: Date

    public init(barcode: String? = nil, name: String, price: Double, quantity: Int = 1) {
        self.id = UUID()
        self.barcode = barcode
        self.name = name
        self.price = price
        self.quantity = quantity
        self.dateAdded = Date()
    }

    public enum CodingKeys: CodingKey {
        case id, barcode, name, price, quantity, dateAdded
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        barcode = try container.decodeIfPresent(String.self, forKey: .barcode)
        name = try container.decode(String.self, forKey: .name)
        price = try container.decode(Double.self, forKey: .price)
        quantity = try container.decode(Int.self, forKey: .quantity)
        dateAdded = try container.decode(Date.self, forKey: .dateAdded)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encodeIfPresent(barcode, forKey: .barcode)
        try container.encode(name, forKey: .name)
        try container.encode(price, forKey: .price)
        try container.encode(quantity, forKey: .quantity)
        try container.encode(dateAdded, forKey: .dateAdded)
    }
}
