//
//  ShoppingItemModel.swift
//  CH4-IOT-CART
//
//  Created by Fadil Himawan on 08/07/26.
//

import SwiftUI

struct ShoppingItem: Identifiable, Equatable {
    let id: UUID
    var name: String
    var isCollected: Bool

    init(id: UUID = UUID(), name: String, isCollected: Bool = false) {
        self.id = id
        self.name = name
        self.isCollected = isCollected
    }
}
