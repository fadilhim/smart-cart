//
//  ShoppingListItemDTO.swift
//  CH4-IOT-CART
//
//  Created by kiki on 08/07/26.
//

import Foundation

struct ShoppingListItemDTO: Codable {
    var name: String
    var createdAt: Date
    var isCollected: Bool
}
