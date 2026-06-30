//
//  NetworkManager.swift
//  CH4-IOT-CART
//
//  Created by kiki on 30/06/26.
//

import SwiftUI
import Network
import Foundation
import Combine
import SharedLogic

class CartServer: ObservableObject {
    var listener: NWListener?
    
    private var activeConnections: [UUID: NWConnection] = [:]

    init() {
        let params = NWParameters.tcp
        params.includePeerToPeer = true
        
        let service = NWListener.Service(type: "_smartcart._tcp")
        listener = try? NWListener(using: params)
        listener?.service = service
        
        listener?.newConnectionHandler = { [weak self] connection in
            self?.setupConnection(connection)
        }
        
        listener?.start(queue: .main)
        print("Cart Server started and advertising service...")
    }
    
    private func setupConnection(_ connection: NWConnection) {
        let id = UUID()
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                self?.activeConnections[id] = connection
                print("Companion connected: \(id)")
            case .failed, .cancelled:
                self?.activeConnections.removeValue(forKey: id)
                print("Companion disconnected: \(id)")
            default:
                break
            }
        }
        connection.start(queue: .main)
    }
    
    func broadcast(item: GroceryItem, action: CartAction) {
        let packet = CartPacket(action: action, item: item)
        guard let data = try? JSONEncoder().encode(packet) else { return }
        
        //sending data
        for connection in activeConnections.values {
            connection.send(content: data, completion: .contentProcessed({ error in
                if let error = error {
                    print("Send error: \(error)")
                }
            }))
        }
    }
}
