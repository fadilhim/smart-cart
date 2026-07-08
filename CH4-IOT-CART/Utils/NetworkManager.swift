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
            }
        }
    }
}
