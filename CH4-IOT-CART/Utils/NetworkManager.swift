//
//  NetworkManager.swift
//  CH4-IOT-CART
//
//  Created by kiki on 30/06/26.
//

import SwiftUI
import Network
import Combine
import SharedLogic
import SwiftData

class CompanionClient: ObservableObject {
    var browser: NWBrowser?
    var connection: NWConnection?
    var modelContext: ModelContext?

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
        
        let params = NWParameters.tcp
        params.includePeerToPeer = true
        
        // Browsing service
        let browser = NWBrowser(for: .bonjour(type: "_smartcart._tcp", domain: nil), using: params)
        
        browser.browseResultsChangedHandler = { results, changes in
            if let result = results.first {
                self.connect(to: result.endpoint)
            }
        }
        browser.start(queue: .main)
    }

    func connect(to endpoint: NWEndpoint) {
        connection = NWConnection(to: endpoint, using: .tcp)
        
        connection?.stateUpdateHandler = { state in
            if state == .ready {
                print("Connected! Starting receive loop.")
                self.receiveLoop()
            }
        }
        connection?.start(queue: .main)
    }

    func receiveLoop() {
        // 1. Add [weak self] to the closure
        connection?.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            
            // 2. Safely unwrap self
            guard let self = self else { return }
            
            if let data = data, let item = try? JSONDecoder().decode(GroceryItem.self, from: data) {
                DispatchQueue.main.async {
                    // Now you can use self.modelContext
                    self.modelContext?.insert(item)
                    try? self.modelContext?.save()
                }
            }
            
            if isComplete {
                self.connection?.cancel()
            } else if error == nil {
                self.receiveLoop()
            }
        }
    }
}
