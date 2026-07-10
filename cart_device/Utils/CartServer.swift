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
import SwiftData

class CartServer: ObservableObject {
    @Published var isConnected: Bool = false
    @Published var isGuestMode: Bool = false
    var listener: NWListener?
    
    var modelContext: ModelContext?
    
    private var activeConnections: [UUID: NWConnection] = [:]
    
    private var receiveBuffers: [UUID: Data] = [:]
    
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
        listener?.cancel()
        
        let params = NWParameters.tcp
        params.includePeerToPeer = true
        
        let tcpOptions = NWProtocolTCP.Options()
        tcpOptions.enableKeepalive = true
        tcpOptions.keepaliveIdle = 2
        params.defaultProtocolStack.transportProtocol = tcpOptions
        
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
                    self?.updateConnectionState()
                    self?.isConnected = true
                    self?.isGuestMode = false
                    
                    self?.receiveLoop(for: id, connection: connection)
                case .failed(let error):
                    print("Connection failed: \(error)")
                    self?.activeConnections.removeValue(forKey: id)
                    self?.isConnected = !(self?.activeConnections.isEmpty ?? true)
                    self?.updateConnectionState()
                case .cancelled:
                    self?.activeConnections.removeValue(forKey: id)
                    self?.isConnected = !(self?.activeConnections.isEmpty ?? true)
                    self?.updateConnectionState()
                default:
                    break
                }
            }
        }
        connection.start(queue: .main)
    }
    
    private func receiveLoop(for id: UUID, connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, context, isComplete, error in
            DispatchQueue.main.async {
                if let data = data, !data.isEmpty {
                    // 1. Append incoming data to the buffer
                    if self?.receiveBuffers[id] == nil { self?.receiveBuffers[id] = Data() }
                    self?.receiveBuffers[id]?.append(data)
                    
                    let buffer = self?.receiveBuffers[id] ?? Data()
                    let bufferString = String(data: buffer, encoding: .utf8) ?? ""
                    
                    // 2. Split the stream by newline to get complete messages
                    let components = bufferString.components(separatedBy: "\n")
                    
                    // If the stream doesn't end with a newline, the last chunk is incomplete.
                    // We save it for the next packet.
                    var incompleteData = ""
                    if !bufferString.hasSuffix("\n") {
                        incompleteData = components.last ?? ""
                    }
                    
                    let completeComponents = bufferString.hasSuffix("\n") ? components : components.dropLast()
                    
                    // 3. Process each complete message
                    for component in completeComponents {
                        if component == "DISCONNECT" {
                            print("📩 Received disconnect command from phone. Dropping connection.")
                            self?.receiveBuffers.removeValue(forKey: id)
                            self?.activeConnections.removeValue(forKey: id)
                            self?.updateConnectionState()
                            connection.cancel()
                            return
                        }
                        else if component.hasPrefix("LANGUAGE:") {
                            let langCode = String(component.dropFirst("LANGUAGE:".count))
                            let selectedLanguage = langCode == "id" ? "Bahasa Indonesia" : "English"
                            
                            print("🌐 Received language preference from phone: \(selectedLanguage)")
                            
                            UserDefaults.standard.set(selectedLanguage, forKey: "appLanguage")
                        }
                        else if !component.isEmpty {
                            if let jsonData = component.data(using: .utf8),
                               let items = try? JSONDecoder().decode([ShoppingListItemDTO].self, from: jsonData),
                               let context = self?.modelContext {
                                print("🛒 Received \(items.count) shopping list items!")

                                do {
                                    let descriptor = FetchDescriptor<ShoppingListItem>()
                                    let existingItems = try context.fetch(descriptor)
                                    existingItems.forEach { context.delete($0) }

                                    for dto in items {
                                        let newItem = ShoppingListItem(name: dto.name, createdAt: dto.createdAt, isCollected: dto.isCollected)
                                        context.insert(newItem)
                                    }

                                    try context.save()
                                } catch {
                                    print("Failed to save incoming shopping list: \(error)")
                                }
                            }
                        }
                    }
                    
                    // 4. Update the buffer with only the incomplete data
                    if let incompleteDataBytes = incompleteData.data(using: .utf8) {
                        self?.receiveBuffers[id] = incompleteDataBytes
                    } else {
                        self?.receiveBuffers.removeValue(forKey: id)
                    }
                }
                
                if isComplete {
                    print("Phone disconnected cleanly.")
                    connection.cancel()
                    self?.activeConnections.removeValue(forKey: id)
                    self?.updateConnectionState()
                } else if let error = error {
                    print("Receive error: \(error)")
                    connection.cancel()
                    self?.activeConnections.removeValue(forKey: id)
                    self?.updateConnectionState()
                } else {
                    self?.receiveLoop(for: id, connection: connection)
                }
            }
        }
    }
    
    private func updateConnectionState() {
        let wasConnected = isConnected
        isConnected = !activeConnections.isEmpty
        
        print("updateConnectionState: wasConnected=\(wasConnected), isConnected=\(isConnected), activeConnections=\(activeConnections.count)")
        
        if wasConnected && !isConnected {
            clearShoppingList()
        }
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
        
        updateConnectionState()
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
    
    func clearShoppingList() {
        print("clearShoppingList() was called!")
        guard let context = modelContext else {
            print("No model context available to clear list.")
            return
        }
        
        do {
            let descriptor = FetchDescriptor<ShoppingListItem>()
            let items = try context.fetch(descriptor)
            
            for item in items {
                context.delete(item)
            }
            try context.save()
            print("Shopping list cleared on tablet.")
        } catch {
            print("Failed to clear shopping list: \(error)")
        }
    }
}
