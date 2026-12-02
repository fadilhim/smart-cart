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
import SharedLogic

/// The phone's side of the pairing transport: browse for the cart, run the handshake, then keep the
/// credential the cart only acks after a human confirmed it. All work runs on the main queue.
final class CompanionClient: ObservableObject {
    @Published private(set) var isConnected = false
    /// A pairing failure worth showing on the scanner. Never carries a secret.
    @Published private(set) var pairingError: String?

    @Published var shoppingListItems: [ShoppingListItem] = []

    var browser: NWBrowser?
    var connection: NWConnection?
    var modelContext: ModelContext?

    private let credentialStore = PairingCredentialStore()
    /// The cart this phone is bound to, remembered so a reconnect needs no QR.
    private static let boundCartDefaultsKey = "smartcart_bound_cart_id"

    private var invitation: PairingInvitation?
    // Shopping-list sync and the language preference move to the authenticated command channel in slice 2.
    private var machine: CartConnectionMachine?
    private var messageDecoder = CartMessageFrameDecoder()
    private var sealedDecoder = CartSealedFrameDecoder()
    private var challenge: CartChallenge?
    private var hello: CartHello?
    private var phoneToCart: CartAuthenticatedStream?
    private var cartToPhone: CartAuthenticatedStream?

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    // MARK: - Pairing

    /// Starts the handshake. Pass the scanned invitation to pair, or nil to reconnect with the
    /// credential from the last pairing. Both paths run the same challenge-response.
    func startPairing(with invitation: PairingInvitation? = nil) {
        dropConnection(message: nil)
        pairingError = nil
        self.invitation = invitation

        guard let cartPeerID = invitation?.cartPeerID ?? boundCartPeerID else {
            pairingError = "Scan the cart's QR code to pair."
            return
        }
        guard invitation != nil || credentialStore.load() != nil else {
            pairingError = "Scan the cart's QR code to pair."
            return
        }
        browse(for: cartPeerID)
    }

    /// Drops the connection but keeps the credential, so reconnecting needs no QR.
    func disconnect() {
        dropConnection(message: nil)
    }

    private var boundCartPeerID: UUID? {
        get {
            guard let raw = UserDefaults.standard.string(forKey: Self.boundCartDefaultsKey) else { return nil }
            return UUID(uuidString: raw)
        }
        set {
            UserDefaults.standard.set(newValue?.uuidString, forKey: Self.boundCartDefaultsKey)
        }
    }

    // MARK: - Transport

    private func browse(for cartPeerID: UUID) {
        let params = NWParameters.tcp
        params.includePeerToPeer = true

        let tcpOptions = NWProtocolTCP.Options()
        tcpOptions.enableKeepalive = true
        tcpOptions.keepaliveIdle = 2
        params.defaultProtocolStack.transportProtocol = tcpOptions

        let browser = NWBrowser(for: .bonjour(type: "_smartcart._tcp", domain: nil), using: params)
        let serviceName = "Cart-\(cartPeerID.uuidString)"

        browser.browseResultsChangedHandler = { [weak self] results, _ in
            DispatchQueue.main.async {
                guard let self, self.connection == nil else { return }
                for result in results {
                    if case .service(let name, _, _, _) = result.endpoint, name == serviceName {
                        self.connect(to: result.endpoint)
                        self.browser?.cancel()
                        self.browser = nil
                        break
                    }
                }
            }
        }

        self.browser = browser
        browser.start(queue: .main)
    }

    private func connect(to endpoint: NWEndpoint) {
        let connection = NWConnection(to: endpoint, using: .tcp)
        self.connection = connection

        connection.stateUpdateHandler = { [weak self, weak connection] state in
            DispatchQueue.main.async {
                guard let self, let connection, self.connection === connection else { return }
                switch state {
                case .ready:
                    // The phone never speaks first: the cart's challenge opens the handshake.
                    self.receiveLoop()
                case .failed:
                    self.dropConnection(message: "Could not reach the cart.")
                case .cancelled:
                    self.dropConnection(message: nil)
                default:
                    break
                }
            }
        }
        connection.start(queue: .main)
    }

    private func receiveLoop() {
        connection?.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            DispatchQueue.main.async {
                guard let self else { return }
                if let data, !data.isEmpty { self.receive(data) }
                if isComplete || error != nil {
                    self.dropConnection(message: "The cart disconnected.")
                } else {
                    self.receiveLoop()
                }
            }
        }
    }

    /// Plaintext frames carry the handshake only; once the streams exist every frame is sealed.
    private func receive(_ data: Data) {
        if cartToPhone != nil {
            receiveSealed(data)
        } else {
            receivePlaintext(data)
        }
    }

    private func receivePlaintext(_ data: Data) {
        let messages: [CartProtocolMessage]
        do {
            messages = try messageDecoder.feed(data)
        } catch {
            dropConnection(message: "The cart sent an unreadable reply.")
            return
        }

        for message in messages {
            if case .challenge(let value) = message, machine == nil {
                // The cart names the session in its challenge, so the phone needs no stored session id.
                challenge = value
                machine = makeMachine(for: value)
            }
            guard var active = machine else {
                dropConnection(message: "The cart sent an unexpected reply.")
                return
            }
            do {
                let responses = try active.handle(message)
                machine = active
                for response in responses {
                    if case .hello(let value) = response { hello = value }
                }
                sendPlain(responses)
                if case .established = active.state { establish() }
            } catch let error as CartHandshakeError {
                dropConnection(message: error == .expired ? "This pairing code has expired." : "The cart rejected the pairing.")
                return
            } catch {
                dropConnection(message: "The cart sent an unreadable reply.")
                return
            }
        }
    }

    private func receiveSealed(_ data: Data) {
        let frames: [Data]
        do {
            frames = try sealedDecoder.feed(data)
        } catch {
            dropConnection(message: "The cart sent an unreadable frame.")
            return
        }
        for frame in frames {
            do {
                // Authenticated and replay-checked. Cart commands arrive here in slice 2; a
                // remote error is the one sealed message this slice acts on.
                guard let plaintext = try cartToPhone?.open(frame) else { continue }
                for message in try messageDecoder.feed(plaintext) {
                    if case .error(let remote) = message {
                        dropConnection(message: remote.message)
                        return
                    }
                }
            } catch {
                dropConnection(message: "The cart connection failed authentication.")
                return
            }
        }
    }

    // MARK: - Handshake state

    private func makeMachine(for challenge: CartChallenge) -> CartConnectionMachine {
        // A scanned QR pairs anew with the invitation secret; only a reconnect signs with the
        // stored credential, which also tells the cart which peer is returning.
        let credential = invitation == nil ? credentialStore.load() : nil
        return CartConnectionMachine(
            role: .phone,
            sessionID: challenge.sessionID,
            cartPeerID: invitation?.cartPeerID ?? boundCartPeerID ?? challenge.cartPeerID,
            invitation: invitation,
            credential: credential,
            peerID: credential?.peerID
        )
    }

    /// A verified ack means the cart holds the same secret, so the binding is worth keeping.
    private func establish() {
        guard let active = machine, case .established(let cartPeerID) = active.state else { return }
        deriveStreams()
        let secret = invitation?.secret ?? credentialStore.load()?.secret
        if let secret {
            do {
                try credentialStore.save(PairingCredential(peerID: active.peerID, secret: secret))
            } catch {
                pairingError = "Could not store the pairing credential."
            }
        }
        boundCartPeerID = cartPeerID
        isConnected = true
    }

    /// Phone frames are keyed by the phone's salt, cart frames by the cart's: each direction has
    /// its own derived key. The machine has already checked both salts are 32 bytes.
    private func deriveStreams() {
        guard phoneToCart == nil, let hello, let challenge else { return }
        guard let secret = invitation?.secret ?? credentialStore.load()?.secret else { return }
        phoneToCart = try? CartAuthenticatedStream(invitationSecret: secret, connectionSalt: hello.phoneSalt, direction: .phoneToCart)
        cartToPhone = try? CartAuthenticatedStream(invitationSecret: secret, connectionSalt: challenge.cartSalt, direction: .cartToPhone)
    }

    // MARK: - Sending

    private func sendPlain(_ messages: [CartProtocolMessage]) {
        for message in messages {
            guard let data = try? CartMessageFraming.encode(message) else {
                dropConnection(message: "Could not encode a reply.")
                return
            }
            connection?.send(content: data, completion: .contentProcessed { error in
                if let error { print("Companion send failed: \(error)") }
            })
        }
    }

    private func dropConnection(message: String?) {
        connection?.stateUpdateHandler = nil
        connection?.cancel()
        connection = nil
        browser?.cancel()
        browser = nil
        machine = nil
        messageDecoder = CartMessageFrameDecoder()
        sealedDecoder = CartSealedFrameDecoder()
        challenge = nil
        hello = nil
        phoneToCart = nil
        cartToPhone = nil
        invitation = nil
        isConnected = false
        if let message { pairingError = message }
    }
}
