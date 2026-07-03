//
//  Product.swift
//  CH4-IOT-CART
//
//  Created by kiki on 30/06/26.
//

import Foundation
import SwiftData

@Model
final class ProductDefinition {
    @Attribute(.unique) var barcode: String
    var name: String
    var aiLabel: String
    var price: Double
    
    init(barcode: String, name: String, aiLabel: String, price: Double) {
        self.barcode = barcode
        self.name = name
        self.aiLabel = aiLabel
        self.price = price
    }
}

@MainActor
class DataService {
    static func seedDatabase(context: ModelContext) {
        let descriptor = FetchDescriptor<ProductDefinition>()
        
        if (try? context.fetchCount(descriptor)) == 0 {
            let products = [
                ProductDefinition(barcode: "11234", name: "Green Apple", aiLabel: "Apple", price: 20000),
                ProductDefinition(barcode: "56789", name: "Ultra Milk", aiLabel: "Milk", price: 15000),
                ProductDefinition(barcode: "99887", name: "Sari Roti", aiLabel: "Bread", price: 12000),
                ProductDefinition(barcode: "8997030380016", name: "Apple", aiLabel: "apple", price: 8000),
            ]
            
            for product in products {
                context.insert(product)
            }
            try? context.save()
            print("Database seeded with \(products.count) items.")
        }
    }
}
