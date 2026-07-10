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

    var promoBuyQuantity: Int?
    var promoDiscountPercent: Double?

    init(
        barcode: String,
        name: String,
        aiLabel: String,
        price: Double,
        promoBuyQuantity: Int? = nil,
        promoDiscountPercent: Double? = nil
    ) {
        self.barcode = barcode
        self.name = name
        self.aiLabel = aiLabel
        self.price = price
        self.promoBuyQuantity = promoBuyQuantity
        self.promoDiscountPercent = promoDiscountPercent
    }
}

@MainActor
class DataService {
    static func seedDatabase(context: ModelContext) {
        do {
            // 1. FETCH AND DELETE EXISTING DATA
            let descriptor = FetchDescriptor<ProductDefinition>()
            let existingProducts = try context.fetch(descriptor)
            
            for product in existingProducts {
                context.delete(product)
            }
            
            // Save the context after deleting
            try context.save()
            print("Successfully erased \(existingProducts.count) old items.")
            
            // 2. RESEED WITH FRESH DATA
            let newProducts = [
                ProductDefinition(
                    barcode: "9780141983769",
                    name: "Why We Sleep", // fixed trailing space
                    aiLabel: "WhyWeSleepBook1",
                    price: 230900
                ),
                ProductDefinition(
                    barcode: "8994887017676",
                    name: "OneMed Duckbill Mask",
                    aiLabel: "onemedduckbillmask",
                    price: 54300,
                    promoBuyQuantity: 2,
                    promoDiscountPercent: 5
                ),
                ProductDefinition(
                    barcode: "99887",
                    name: "Tomato",
                    aiLabel: "tomato",
                    price: 12000
                ),
                ProductDefinition(
                    barcode: "8997030380016",
                    name: "Apple",
                    aiLabel: "apple",
                    price: 8000,
                    promoBuyQuantity: 3,
                    promoDiscountPercent: 10
                )
            ]

            for product in newProducts {
                context.insert(product)
            }
            
            // Save the new items
            try context.save()
            print("Database re-seeded with \(newProducts.count) fresh items.")
            
        } catch {
            print("Failed to reset and seed database: \(error.localizedDescription)")
        }
    }
}
