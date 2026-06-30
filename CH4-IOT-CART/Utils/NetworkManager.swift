//
//  NetworkManager.swift
//  CH4-IOT-CART
//
//  Created by kiki on 30/06/26.
//

import SwiftUI
import Network
import Combine

class CompanionClient: ObservableObject {
    var browser: NWBrowser?

    init() {
        let params = NWParameters.tcp
        params.includePeerToPeer = true
        
        // Browsing for the service type we defined in Info.plist
        let browser = NWBrowser(for: .bonjour(type: "_smartcart._tcp", domain: nil), using: params)
        
        browser.browseResultsChangedHandler = { results, changes in
            if let result = results.first {
                self.connect(to: result.endpoint)
            }
        }
        browser.start(queue: .main)
    }

    func connect(to endpoint: NWEndpoint) {
        let connection = NWConnection(to: endpoint, using: .tcp)
        connection.start(queue: .main)
        print("Connected to Cart!")
    }
}
