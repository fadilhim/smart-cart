//
//  NetworkManager.swift
//  CH4-IOT-CART
//
//  Created by kiki on 30/06/26.
//

import SwiftUI
import Network
import Combine

class CartServer: ObservableObject {
    var listener: NWListener?

    init() {
        let params = NWParameters.tcp
        params.includePeerToPeer = true
        listener = try? NWListener(using: params, on: 8080)
        
        listener?.newConnectionHandler = { connection in
            connection.start(queue: .main)
        }
        listener?.start(queue: .main)
    }
    
    func broadcast(item: GroceryItem) {
        // Logic to encode and send data to connected iPhone
    }
}
