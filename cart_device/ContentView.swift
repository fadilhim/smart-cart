//
//  ContentView.swift
//  cart_device
//
//  Created by kiki on 30/06/26.
//

import SwiftUI
import SwiftData

struct ContentView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var connectionManager = CartServer()
    /// The cart is owned here rather than by the cart screen, so its writer exists as soon as a session does. A
    /// phone that establishes during the first pairing, or a cold reconnect, is then sent the cart instead of
    /// nothing.
    @StateObject private var cartManager: CartManager
    /// Verification lives here too, so a scan that is waiting for review survives the cart screen being swapped
    /// out and back (a disconnect, for example).
    @StateObject private var verification: VerificationCoordinator
    @State private var sessionRepository: CartSessionRepository?
    @State private var session: CartSession?
    @State private var sessionError: CartSessionStoreError?

    init() {
        let cartManager = CartManager()
        _cartManager = StateObject(wrappedValue: cartManager)
        _verification = StateObject(wrappedValue: VerificationCoordinator(cartManager: cartManager))
    }
    
    var body: some View {
        Group {
            if let sessionError {
                VStack(spacing: 12) {
                    Text(sessionError.message)
                    Button("Retry") { loadSession() }
                }
            } else if session == nil {
                Text("Loading cart session…")
            } else if connectionManager.isConnected {
                HomeScreen()
                    .environmentObject(connectionManager)
                    .environmentObject(cartManager)
                    .environmentObject(verification)
            } else {
                QRCodeScreen()
                    .environmentObject(connectionManager)
            }
        }
        .onAppear {
            connectionManager.modelContext = modelContext
            if session == nil { loadSession() }
        }
        .onChange(of: scenePhase) { _, phase in
            // The provenance queue lives in memory only, so leaving the foreground is the last chance to write it.
            guard phase != .active else { return }
            verification.flushUnsavedOutcomes()
        }
    }

    private func loadSession() {
        let repository = sessionRepository ?? CartSessionRepository(container: modelContext.container)
        sessionRepository = repository
        do {
            let loaded = try repository.loadOrCreateActiveSession()
            session = loaded
            // Wired before the server is attached, so no connection can be accepted before the cart it publishes
            // exists.
            cartManager.modelContext = modelContext
            cartManager.snapshotPublisher = connectionManager
            connectionManager.snapshotSource = cartManager
            connectionManager.commandHandler = cartManager
            connectionManager.attach(session: loaded, repository: repository)
            sessionError = nil
        } catch let error as CartSessionStoreError {
            sessionError = error
        } catch {
            sessionError = .readFailed(error)
        }
    }
}

#Preview {
    ContentView()
}
