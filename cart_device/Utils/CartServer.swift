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

class CartServer: ObservableObject {
    @Published var isConnected: Bool = false
    @Published var isGuestMode: Bool = false
    var listener: NWListener?
    
    private var activeConnections: [UUID: NWConnection] = [:]
    
    let cartID: String

    init() {
        if let savedID = UserDefaults.standard.string(forKey: "cart_device_id") {
            self.cartID = savedID
        } else {
            let newID = UUID().uuidString
            UserDefaults.standard.set(newID, forKey: "cart_device_id")
            self.cartID = newID
        }
        
        startListener()
    }
    
    func startListener() {
        let params = NWParameters.tcp
        params.includePeerToPeer = true
        
        let service = NWListener.Service(name: "Cart-\(cartID)", type: "_smartcart._tcp")
        listener = try? NWListener(using: params)
        listener?.service = service
        
        listener?.newConnectionHandler = { [weak self] connection in
            self?.setupConnection(connection)
        }
        
        listener?.start(queue: .main)
        print("Cart Server started and advertising service: Cart-\(cartID)")
    }
    
    private func setupConnection(_ connection: NWConnection) {
        let id = UUID()
        connection.stateUpdateHandler = { [weak self] state in
            DispatchQueue.main.async {
                switch state {
                case .ready:
                    self?.activeConnections[id] = connection
                    let helloData = "READY".data(using: .utf8)!
                    connection.send(content: helloData, completion: .contentProcessed({ _ in }))
                    self?.isConnected = true
                    self?.isGuestMode = false
                case .failed(let error):
                    print("Connection failed: \(error)")
                    self?.activeConnections.removeValue(forKey: id)
                    self?.isConnected = !(self?.activeConnections.isEmpty ?? true)
                case .cancelled:
                    self?.activeConnections.removeValue(forKey: id)
                    self?.isConnected = !(self?.activeConnections.isEmpty ?? true)
                default:
                    break
                }
            }
        }
        connection.start(queue: .main)
    }
    
    private func updateConnectionState() {
        isConnected = !activeConnections.isEmpty
    }
    
    func enterGuestMode() {
        isGuestMode = true
        isConnected = true
        stopListener()
    }
    
    func disconnect() {
        activeConnections.values.forEach { $0.cancel() }
        activeConnections.removeAll()
        isConnected = false
        isGuestMode = false
        startListener()
    }
    
    private func stopListener() {
        listener?.cancel()
        listener = nil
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
