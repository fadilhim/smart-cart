//
//  MockReceiptData.swift
//  CH4-IOT-CART
//
//  Created by kiki on 07/07/26.
//

//
//  MockDataGenerator.swift
//  CH4-IOT-CART
//

//
//  MockData.swift
//  CH4-IOT-CART
//

import Foundation
import SwiftData

enum MockData {
    
    // MARK: - Receipt 1 (Today)
    static let itemsToday = [
        GroceryItem(name: "Apple Fuji", price: 5000, quantity: 3),
        GroceryItem(name: "Fresh Milk 1L", price: 18000, quantity: 1),
        GroceryItem(name: "Sliced Bread", price: 12000, quantity: 2)
    ]
    static let receiptToday = Receipt(
        items: itemsToday,
        totalAmount: 57000
    )
    static let receiptToday2 = Receipt(
        items: itemsToday,
        totalAmount: 57000
    )
    
    // MARK: - Receipt 2 (Yesterday)
    static let itemsYesterday = [
        GroceryItem(name: "Chicken Breast", price: 45000, quantity: 1),
        GroceryItem(name: "Broccoli", price: 8000, quantity: 2)
    ]
    static let receiptYesterday = Receipt(
        items: itemsYesterday,
        totalAmount: 61000
    )
    
    // MARK: - Receipt 3 (Last Week)
    static let itemsLastWeek = [
        GroceryItem(name: "Coffee Beans", price: 85000, quantity: 1),
        GroceryItem(name: "Sugar 1kg", price: 15000, quantity: 1),
        GroceryItem(name: "Creamer", price: 22000, quantity: 1),
        GroceryItem(name: "Mineral Water", price: 4000, quantity: 6)
    ]
    static let receiptLastWeek = Receipt(
        items: itemsLastWeek,
        totalAmount: 146000
    )
    
    // MARK: - Helper to adjust dates
    static func setupDates() {
        let calendar = Calendar.current
        
        // Today
        receiptToday.transactionDate = Date()
        receiptToday2.transactionDate = Date()
        
        // Yesterday
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: Date()) {
            receiptYesterday.transactionDate = yesterday
        }
        
        // 5 days ago
        if let lastWeek = calendar.date(byAdding: .day, value: -5, to: Date()) {
            receiptLastWeek.transactionDate = lastWeek
        }
    }
}
