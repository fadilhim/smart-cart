//
//  CartManager.swift
//  CH4-IOT-CART
//
//  Created by kiki on 02/07/26.
//

import SwiftUI
import SwiftData
import Combine

class CartManager: ObservableObject {
    @Published var expectedItems: [String: Int] = [:]
    @Published var verifiedCart: [String: Int] = [:]
    
    @Published var recommendations: [(name: String, aiLabel: String, confidence: Double)] = []
    
    @Published var verificationSuccess: Bool = false
    
    @Published var showTheftAlert: Bool = false
    @Published var alertMessage: String = ""
    
    var modelContext: ModelContext?
    
    private let aprioriEngine = AprioriEngine()
    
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
    func registerScan(barcode: String) -> Bool {
        guard let context = modelContext else {
            print("CARTMANAGER ERROR: modelContext is nil!")
            return false
        }
        
        let descriptor = FetchDescriptor<ProductDefinition>(predicate: #Predicate { $0.barcode == barcode })
        
        do {
            if let product = try context.fetch(descriptor).first {
                let aiLabel = product.aiLabel.lowercased()
                expectedItems[aiLabel, default: 0] += 1
                
                print("CARTMANAGER SUCCESS: Found '\(product.name)'. AI Label: '\(aiLabel)'.")
                return true
                
            } else {
                print("CARTMANAGER WARNING: Barcode '\(barcode)' NOT FOUND in database.")
                return false
            }
        } catch {
            print("CARTMANAGER ERROR: fetching product: \(error)")
            return false
        }
    }
    
    //rear cam
    func verifyItemInCart(detectedItemName: String) {
        guard let context = modelContext else { return }
        let aiLabel = detectedItemName.lowercased()
        
        if let expectedCount = expectedItems[aiLabel], expectedCount > 0 {
            expectedItems[aiLabel] = expectedCount - 1
            verifiedCart[aiLabel, default: 0] += 1
            
            print("Verified: '\(aiLabel)' entered the cart. Remaining expected: \(expectedItems[aiLabel]!)")
            
            let descriptor = FetchDescriptor<ProductDefinition>(predicate: #Predicate { $0.aiLabel == aiLabel })
            if let product = try? context.fetch(descriptor).first {
                let newItem = GroceryItem(name: product.name, price: product.price, quantity: 1)
                context.insert(newItem)
                try? context.save()
            }
            
            if expectedItems[aiLabel] == 0 {
                expectedItems.removeValue(forKey: aiLabel)
            }
            
            verificationSuccess = true
            
            updateRecommendations()
            
        } else {
            print("ALERT: Unverified item '\(aiLabel)' entered the cart!")
            alertMessage = "Unverified item detected in cart: \(aiLabel)"
            showTheftAlert = true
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
}
