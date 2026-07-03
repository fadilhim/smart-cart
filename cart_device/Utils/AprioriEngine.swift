//
//  AprioriEngine.swift
//  CH4-IOT-CART
//
//  Created by kiki on 03/07/26.
//

import Foundation

class AprioriEngine {
    private var rules: [String: [(item: String, confidence: Double)]] = [:]

    func train(transactions: [[String]], minSupport: Double = 0.2, minConfidence: Double = 0.5) {
        let totalTransactions = Double(transactions.count)
        guard totalTransactions > 0 else { return }

        // count frequency
        var itemCounts: [String: Int] = [:]
        for transaction in transactions {
            for item in Set(transaction) {
                itemCounts[item, default: 0] += 1
            }
        }

        // filter 1 itemset
        let frequentItems = itemCounts.filter { (Double($0.value) / totalTransactions) >= minSupport }

        // count pair frequency
        var pairCounts: [String: [String: Int]] = [:]
        for transaction in transactions {
            let uniqueItems = Array(Set(transaction))
            for i in 0..<uniqueItems.count {
                for j in 0..<uniqueItems.count {
                    if i != j {
                        let itemA = uniqueItems[i]
                        let itemB = uniqueItems[j]
                        if frequentItems[itemA] != nil && frequentItems[itemB] != nil {
                            if pairCounts[itemA] == nil { pairCounts[itemA] = [:] }
                            pairCounts[itemA]?[itemB, default: 0] += 1
                        }
                    }
                }
            }
        }

        // generating rule
        rules.removeAll()
        for (itemA, pairs) in pairCounts {
            var validRules: [(item: String, confidence: Double)] = []

            for (itemB, countAB) in pairs {
                let confidence = Double(countAB) / Double(itemCounts[itemA] ?? 1)
                if confidence >= minConfidence {
                    validRules.append((item: itemB, confidence: confidence))
                }
            }

            if !validRules.isEmpty {
                // Sort
                rules[itemA] = validRules.sorted { $0.confidence > $1.confidence }
            }
        }
        
        print("Apriori Engine trained with \(totalTransactions) transactions. Generated rules for \(rules.count) items.")
    }

    func getRecommendations(for currentItems: [String]) -> [(item: String, confidence: Double)] {
        var recommendations: [(item: String, confidence: Double)] = []
        
        for item in currentItems {
            if let rulesForItem = rules[item] {
                for rule in rulesForItem {
                    if !currentItems.contains(rule.item) && !recommendations.contains(where: { $0.item == rule.item }) {
                        recommendations.append(rule)
                    }
                }
            }
        }
        return recommendations.sorted { $0.confidence > $1.confidence }
    }
}
