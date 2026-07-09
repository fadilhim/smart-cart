//
//  CartManager.swift
//  CH4-IOT-CART
//
//  Created by kiki on 02/07/26.
//

import SwiftUI
import SwiftData
import Combine

enum VerifyItemResult {
    case matched(ProductDefinition)
    case notFound(barcode: String)
    case notInCart(ProductDefinition)
    case missingContext
    case failed(Error)
}

class CartManager: ObservableObject {
    @Published var expectedItems: [String: Int] = [:]
    @Published var verifiedCart: [String: Int] = [:]
    
    @Published var products: [ProductDefinition] = []
    
    @Published var recommendations: [(name: String, aiLabel: String, confidence: Double)] = []
    
    @Published var verificationSuccess: Bool = false
    
    @Published var showTheftAlert: Bool = false
    @Published var alertMessage: String = ""
    @Published var isRemovingItem: Bool = false
    
    var modelContext: ModelContext?
    
    private let aprioriEngine = AprioriEngine()
    
    func resetSession() {
        expectedItems.removeAll()
        verifiedCart.removeAll()
        products.removeAll()
        recommendations.removeAll()
        verificationSuccess = false
        showTheftAlert = false
        alertMessage = ""
        isRemovingItem = false
    }
    
    init() {
        trainWithMockData()
    }
    
    private func trainWithMockData() {
        let historicalTransactions = [
            ["apple", "milk"],
            ["apple", "milk", "bread"],
            ["milk", "bread"],
            ["apple", "bread"],
            ["apple", "milk"],
            ["milk", "bread", "apple"]
        ]
        
        aprioriEngine.train(transactions: historicalTransactions, minSupport: 0.3, minConfidence: 0.5)
    }
    
    //front cam
    func registerScan(barcode: String) -> VerifyItemResult {
        print("registerscan barcode: \(barcode)")
        guard let context = modelContext else {
            print("CARTMANAGER ERROR: modelContext is nil!")
            return .missingContext
        }
        
        let descriptor = FetchDescriptor<ProductDefinition>(predicate: #Predicate { $0.barcode == barcode })
        
        do {
            if let product = try context.fetch(descriptor).first {
                let aiLabel = product.aiLabel.lowercased()
                expectedItems[aiLabel, default: 0] += 1
                
                print("CARTMANAGER SUCCESS: Found '\(product.name)'. AI Label: '\(aiLabel)'.")
                return .matched(product)
            } else {
                print("CARTMANAGER WARNING: Barcode '\(barcode)' NOT FOUND in database.")
                return .notFound(barcode: barcode)
            }
        } catch {
            print("CARTMANAGER ERROR: fetching product: \(error)")
            return .failed(error)
        }
    }
    
    //rear cam
    func verifyItemInCart(detectedItemName: String) {
        guard let context = modelContext else { return }
        let aiLabel = detectedItemName.lowercased()
        
        if let expectedCount = expectedItems[aiLabel], expectedCount > 0 {
            
            DispatchQueue.main.async {
                self.expectedItems[aiLabel] = expectedCount - 1
                self.verifiedCart[aiLabel, default: 0] += 1
                
                print("Verified: '\(aiLabel)' entered the cart. Remaining expected: \(self.expectedItems[aiLabel]!)")
                
                let productDescriptor = FetchDescriptor<ProductDefinition>(predicate: #Predicate { $0.aiLabel == aiLabel })
                do {
                    if let product = try context.fetch(productDescriptor).first {
                        let itemName = product.name
                        let cartItemDescriptor = FetchDescriptor<GroceryItem>(predicate: #Predicate { $0.name == itemName })
                        
                        if let existingItem = try context.fetch(cartItemDescriptor).first {
                            existingItem.quantity += 1
                        } else {
                            let newItem = GroceryItem(name: product.name, price: product.price, quantity: 1)
                            context.insert(newItem)
                        }
                        
                        try context.save()
                        print("CARTMANAGER SUCCESS: Added verified item '\(product.name)' to cart UI.")
                    } else {
                        print("CARTMANAGER WARNING: Verified AI label '\(aiLabel)' has no matching product definition.")
                    }
                } catch {
                    print("CARTMANAGER ERROR: Failed to add verified item to cart UI: \(error)")
                }
                
                if self.expectedItems[aiLabel] == 0 {
                    self.expectedItems.removeValue(forKey: aiLabel)
                }
                
                self.verificationSuccess = true
                self.updateRecommendations()
            }
            
        } else {
            DispatchQueue.main.async {
                print("ALERT: Unverified item '\(aiLabel)' entered the cart!")
                self.alertMessage = "Unverified item detected in cart: \(aiLabel)"
                self.showTheftAlert = true
            }
        }
    }
    
    private func updateRecommendations() {
        guard let context = modelContext else {
            print(" [DEBUG] modelContext is nil in updateRecommendations")
            return
        }
        
        let currentLabels = Array(verifiedCart.keys)
        print("Asking Apriori for recommendations based on: \(currentLabels)")
        
        let suggestedLabels = aprioriEngine.getRecommendations(for: currentLabels)
        print("Apriori returned: \(suggestedLabels)")
        
        var finalRecommendations: [(name: String, aiLabel: String, confidence: Double)] = []
        
        for suggestion in suggestedLabels {
            let targetLabel = suggestion.item
            
            let descriptor = FetchDescriptor<ProductDefinition>(predicate: #Predicate { $0.aiLabel == targetLabel })
            
            if let product = try? context.fetch(descriptor).first {
                finalRecommendations.append((name: product.name, aiLabel: product.aiLabel, confidence: suggestion.confidence))
            }
        }
        
        DispatchQueue.main.async {
            self.recommendations = finalRecommendations
            print("UI Recommendations updated: \(finalRecommendations.count) items")
        }
    }
    
    func removeScannedItem(barcode: String, expectedItem: GroceryItem) -> VerifyItemResult {
        guard let context = modelContext else {
            return .missingContext
        }

        let productDescriptor = FetchDescriptor<ProductDefinition>(
            predicate: #Predicate { $0.barcode == barcode }
        )

        do {
            guard let scannedProduct = try context.fetch(productDescriptor).first else {
                return .notFound(barcode: barcode)
            }

            guard scannedProduct.name == expectedItem.name else {
                return .notInCart(scannedProduct)
            }

            let itemName = expectedItem.name
            let cartItemDescriptor = FetchDescriptor<GroceryItem>(
                predicate: #Predicate { $0.name == itemName }
            )

            guard let cartItem = try context.fetch(cartItemDescriptor).first else {
                return .notInCart(scannedProduct)
            }

            if cartItem.quantity > 1 {
                cartItem.quantity -= 1
            } else {
                context.delete(cartItem)
            }

            try context.save()
            print("CARTMANAGER SUCCESS: Removed verified item '\(scannedProduct.name)' from cart UI.")
            return .matched(scannedProduct)
        } catch {
            print("CARTMANAGER ERROR: Failed to remove scanned item: \(error)")
            return .failed(error)
        }
    }
}
