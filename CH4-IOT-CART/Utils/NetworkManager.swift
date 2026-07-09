//
//  NetworkManager.swift
//  CH4-IOT-CART
//
//  Created by kiki on 30/06/26.
//

import SwiftUI
import Network
import Combine
import SwiftData

class CompanionClient: ObservableObject {
    @Published var isConnected: Bool = false
    
    @Published var shoppingListItems: [ShoppingListItem] = []
    
    var browser: NWBrowser?
    var connection: NWConnection?
    var modelContext: ModelContext?

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }
    
    func startBrowsing(for cartID: String) {
        let params = NWParameters.tcp
        params.includePeerToPeer = true
        
        let tcpOptions = NWProtocolTCP.Options()
        tcpOptions.enableKeepalive = true
        tcpOptions.keepaliveIdle = 2
        params.defaultProtocolStack.transportProtocol = tcpOptions
        
        let browser = NWBrowser(for: .bonjour(type: "_smartcart._tcp", domain: nil), using: params)
        
        browser.browseResultsChangedHandler = { [weak self] (results: Set<NWBrowser.Result>, changes: Set<NWBrowser.Result.Change>) in
            
            for result in results {
                if case .service(let name, _, _, _) = result.endpoint {
                    if name == "Cart-\(cartID)" {
                        self?.connect(to: result.endpoint)
                        
                        self?.browser?.cancel()
                        break
                    }
                }
            }
        }
        
        self.browser = browser
        
        browser.start(queue: .main)
    }

    func connect(to endpoint: NWEndpoint) {
        connection = NWConnection(to: endpoint, using: .tcp)
        
        connection?.stateUpdateHandler = { [weak self] state in
            DispatchQueue.main.async {
                switch state {
                case .ready:
                    self?.isConnected = true
                    print("Connected to Cart!")
                    self?.receiveLoop()
                    
                    self?.sendLanguagePreference()
                    self?.sendShoppingList()
                case .failed(let error):
                    print("Connection failed: \(error)")
                    self?.isConnected = false
                case .cancelled:
                    self?.isConnected = false
                default:
                    break
                }
            }
        }
        connection?.start(queue: .main)
    }

    func receiveLoop() {
        connection?.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self = self else { return }
            
            if let data = data, !data.isEmpty {
                DispatchQueue.main.async {
                    self.isConnected = true
                }
                
                if let item = try? JSONDecoder().decode(GroceryItem.self, from: data) {
                    DispatchQueue.main.async {
                        self.modelContext?.insert(item)
                        try? self.modelContext?.save()
                    }
                }
            }
            
            if isComplete {
                self.connection?.cancel()
                DispatchQueue.main.async { self.isConnected = false }
            } else if error == nil {
                self.receiveLoop()
            } else {
                print("Receive error (Tablet likely disconnected): \(error!)")
                self.connection?.cancel()
                DispatchQueue.main.async { self.isConnected = false }
            }
        }
    }
    
    func disconnect() {
        if let connection = connection {
            var byeData = "DISCONNECT".data(using: .utf8)!
            byeData.append("\n".data(using: .utf8)!)
            
            connection.send(content: byeData, completion: .contentProcessed({ [weak self] _ in
                self?.browser?.cancel()
                self?.browser = nil
                self?.connection?.cancel()
                self?.connection = nil
                DispatchQueue.main.async {
                    self?.isConnected = false
                }
            }))
        } else {
            browser?.cancel()
            browser = nil
            isConnected = false
        }
    }
    
    func sendShoppingList() {
        guard let context = modelContext else { return }
        let descriptor = FetchDescriptor<ShoppingListItem>()
        guard let items = try? context.fetch(descriptor) else { return }
        
        let dtos = items.map {
            ShoppingListItemDTO(name: $0.name, createdAt: $0.createdAt, isCollected: $0.isCollected)
        }
        
        if var data = try? JSONEncoder().encode(dtos) {
            data.append("\n".data(using: .utf8)!)
            
            connection?.send(content: data, completion: .contentProcessed({ error in
                if let error = error {
                    print("Failed to send shopping list: \(error)")
                } else {
                    print("Successfully sent \(dtos.count) items to tablet!")
                }
            }))
        }
    }
    
    func sendLanguagePreference() {
        let language = UserDefaults.standard.string(forKey: "appLanguage") ?? "English"
        let langCode = language == "Bahasa Indonesia" ? "id" : "en"
        
        let message = "LANGUAGE:\(langCode)\n"
        
        if let data = message.data(using: .utf8) {
            connection?.send(content: data, completion: .contentProcessed({ error in
                if let error = error {
                    print("Failed to send language preference: \(error)")
                } else {
                    print("Successfully sent language preference: \(langCode)")
                }
            }))
        }
    }
}
