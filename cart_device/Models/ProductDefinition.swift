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
        let descriptor = FetchDescriptor<ProductDefinition>()

        if (try? context.fetchCount(descriptor)) == 0 {
            let products = [
                ProductDefinition(
                    barcode: "11234",
                    name: "Why We Sleep by ",
                    aiLabel: "book",
                    price: 230900
                ),
                ProductDefinition(
                    barcode: "56789",
                    name: "OneMed Duckbill Mask",
                    aiLabel: "mask",
                    price: 54300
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
                ),
            ]

            for product in products {
                context.insert(product)
            }
            try? context.save()
            print("Database seeded with \(products.count) items.")
        }
    }
}
