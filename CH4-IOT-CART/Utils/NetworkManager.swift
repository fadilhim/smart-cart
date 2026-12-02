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

    /// Identity of the current attempt. Every async callback checks it, so a cancelled attempt can
    /// never read, send on, or drop the connection that replaced it.
    private var attemptID: UUID?
    private var invitation: PairingInvitation?
    // Shopping-list sync and the language preference move to the authenticated command channel in slice 2.
    private var machine: CartConnectionMachine?
    private var messageDecoder = CartMessageFrameDecoder()
    private var sealedDecoder = CartSealedFrameDecoder()
    private var challenge: CartChallenge?
    private var hello: CartHello?
    private var phoneToCart: CartAuthenticatedStream?
    private var cartToPhone: CartAuthenticatedStream?
    /// The credential this attempt wrote, and the one it replaced, so a failed handshake can put
    /// the Keychain back exactly as it found it.
    private var attemptCredential: PairingCredential?
    private var credentialBeforeAttempt: PairingCredential?
    private var credentialWriteFailed = false

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    // MARK: - Pairing

    /// True when a stored credential and the remembered cart make a QR-free reconnect possible.
    /// Also false while an attempt is live, so the action is never offered mid-handshake.
    var canReconnect: Bool {
        !isConnected && connection == nil && browser == nil && boundCartPeerID != nil && credentialStore.load() != nil
    }

    /// Starts the handshake. Pass the scanned invitation to pair, or nil to reconnect with the
    /// credential from the last pairing. Both paths run the same challenge-response.
    func startPairing(with invitation: PairingInvitation? = nil) {
        resetTransport(message: nil)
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
        let attempt = UUID()
        attemptID = attempt
        browse(for: cartPeerID, attempt: attempt)
    }

    /// Reconnects at most once per screen appearance, and only when a credential and the remembered
    /// cart exist. It never retries by itself, so a cart that is off stays off.
    func reconnectIfPaired() {
        guard !isConnected, connection == nil, browser == nil, canReconnect else { return }
        startPairing()
    }

    /// Drops the connection but keeps the credential, so reconnecting needs no QR.
    func disconnect() {
        resetTransport(message: nil)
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

    private func isCurrent(_ attempt: UUID) -> Bool {
        attemptID == attempt
    }

    // MARK: - Transport

    private func browse(for cartPeerID: UUID, attempt: UUID) {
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
                guard let self, self.isCurrent(attempt), self.connection == nil else { return }
                for result in results {
                    if case .service(let name, _, _, _) = result.endpoint, name == serviceName {
                        self.connect(to: result.endpoint, attempt: attempt)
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

    private func connect(to endpoint: NWEndpoint, attempt: UUID) {
        let connection = NWConnection(to: endpoint, using: .tcp)
        self.connection = connection

        connection.stateUpdateHandler = { [weak self] state in
            DispatchQueue.main.async {
                guard let self, self.isCurrent(attempt) else { return }
                switch state {
                case .ready:
                    // The phone never speaks first: the cart's challenge opens the handshake.
                    self.receiveLoop(attempt: attempt)
                case .failed:
                    self.failAttempt("Could not reach the cart.", attempt: attempt)
                case .cancelled:
                    self.failAttempt(nil, attempt: attempt)
                default:
                    break
                }
            }
        }
        connection.start(queue: .main)
    }

    private func receiveLoop(attempt: UUID) {
        guard isCurrent(attempt), let connection else { return }
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            DispatchQueue.main.async {
                guard let self, self.isCurrent(attempt) else { return }
                if let data, !data.isEmpty { self.receive(data, attempt: attempt) }
                guard self.isCurrent(attempt) else { return }
                if isComplete || error != nil {
                    self.failAttempt("The cart disconnected.", attempt: attempt)
                } else {
                    self.receiveLoop(attempt: attempt)
                }
            }
        }
    }

    /// Plaintext frames carry the handshake only; once the streams exist every frame is sealed.
    private func receive(_ data: Data, attempt: UUID) {
        guard isCurrent(attempt) else { return }
        if cartToPhone != nil {
            receiveSealed(data, attempt: attempt)
        } else {
            receivePlaintext(data, attempt: attempt)
        }
    }

    private func receivePlaintext(_ data: Data, attempt: UUID) {
        let messages: [CartProtocolMessage]
        do {
            messages = try messageDecoder.feed(data)
        } catch {
            failAttempt("The cart sent an unreadable reply.", attempt: attempt)
            return
        }

        for message in messages {
            if case .challenge(let value) = message, machine == nil {
                // The cart names the session in its challenge, so the phone needs no stored session id.
                challenge = value
                let newMachine = makeMachine(for: value)
                machine = newMachine
                // Written before the hello goes out: a lost ack or a crash after the cart confirmed
                // must not leave a bound cart and a phone that cannot recover.
                prepareCredential(for: newMachine)
            }
            guard var active = machine else {
                failAttempt("The cart sent an unexpected reply.", attempt: attempt)
                return
            }
            do {
                let responses = try active.handle(message)
                machine = active
                for response in responses {
                    if case .hello(let value) = response { hello = value }
                }
                sendPlain(responses, attempt: attempt)
                guard isCurrent(attempt) else { return }
                if case .established = active.state { establish() }
            } catch let error as CartHandshakeError {
                failAttempt(error == .expired ? "This pairing code has expired." : "The cart rejected the pairing.", attempt: attempt)
                return
            } catch {
                failAttempt("The cart sent an unreadable reply.", attempt: attempt)
                return
            }
        }
    }

    private func receiveSealed(_ data: Data, attempt: UUID) {
        let frames: [Data]
        do {
            frames = try sealedDecoder.feed(data)
        } catch {
            failAttempt("The cart sent an unreadable frame.", attempt: attempt)
            return
        }
        for frame in frames {
            do {
                // Authenticated and replay-checked. Cart commands arrive here in slice 2; a
                // remote error is the one sealed message this slice acts on.
                guard let plaintext = try cartToPhone?.open(frame) else { continue }
                for message in try messageDecoder.feed(plaintext) {
                    if case .error(let remote) = message {
                        failAttempt(remote.message, attempt: attempt)
                        return
                    }
                }
            } catch {
                failAttempt("The cart connection failed authentication.", attempt: attempt)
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

    /// Writes the credential the cart is about to confirm, before the hello is sent. Remembers what
    /// was stored first so a failed handshake only ever undoes this attempt's own write.
    private func prepareCredential(for active: CartConnectionMachine) {
        guard attemptCredential == nil, credentialBeforeAttempt == nil else { return }
        let existing = credentialStore.load()
        guard let secret = invitation?.secret ?? existing?.secret else { return }
        credentialBeforeAttempt = existing
        let credential = PairingCredential(peerID: active.peerID, secret: secret)
        do {
            try credentialStore.save(credential)
            attemptCredential = credential
            credentialWriteFailed = false
        } catch {
            credentialWriteFailed = true
            pairingError = "Could not store the pairing credential."
        }
    }

    /// A verified ack means the cart holds the same secret, so the binding is worth keeping.
    private func establish() {
        guard let active = machine, case .established(let cartPeerID) = active.state else { return }
        guard !credentialWriteFailed, attemptCredential != nil else {
            // Without a stored credential the phone cannot come back, so it must not claim the cart either.
            pairingError = "Could not store the pairing credential."
            return
        }
        deriveStreams()
        boundCartPeerID = cartPeerID
        attemptCredential = nil
        credentialBeforeAttempt = nil
        isConnected = true
    }

    /// Undoes only a credential this attempt wrote, and only while the handshake is unproven.
    private func rollbackCredential() {
        defer {
            attemptCredential = nil
            credentialBeforeAttempt = nil
            credentialWriteFailed = false
        }
        guard attemptCredential != nil, !isConnected else { return }
        do {
            if let credentialBeforeAttempt {
                try credentialStore.save(credentialBeforeAttempt)
            } else {
                try credentialStore.delete()
            }
        } catch {
            pairingError = "Could not undo the pairing credential."
        }
    }

    /// Phone frames are keyed by the phone's salt, cart frames by the cart's: each direction has
    /// its own derived key. The machine has already checked both salts are 32 bytes.
    private func deriveStreams() {
        guard phoneToCart == nil, let hello, let challenge, let secret = attemptCredential?.secret else { return }
        phoneToCart = try? CartAuthenticatedStream(invitationSecret: secret, connectionSalt: hello.phoneSalt, direction: .phoneToCart)
        cartToPhone = try? CartAuthenticatedStream(invitationSecret: secret, connectionSalt: challenge.cartSalt, direction: .cartToPhone)
    }

    // MARK: - Sending

    private func sendPlain(_ messages: [CartProtocolMessage], attempt: UUID) {
        guard isCurrent(attempt) else { return }
        for message in messages {
            guard let data = try? CartMessageFraming.encode(message) else {
                failAttempt("Could not encode a reply.", attempt: attempt)
                return
            }
            connection?.send(content: data, completion: .contentProcessed { error in
                if let error { print("Companion send failed: \(error)") }
            })
        }
    }

    /// Ends the attempt that produced this callback: rolls back an unproven credential write, then
    /// tears the transport down. Stale attempts are ignored.
    private func failAttempt(_ message: String?, attempt: UUID) {
        guard isCurrent(attempt) else { return }
        rollbackCredential()
        resetTransport(message: message)
    }

    private func resetTransport(message: String?) {
        connection?.stateUpdateHandler = nil
        connection?.cancel()
        connection = nil
        browser?.cancel()
        browser = nil
        attemptID = nil
        machine = nil
        messageDecoder = CartMessageFrameDecoder()
        sealedDecoder = CartSealedFrameDecoder()
        challenge = nil
        hello = nil
        phoneToCart = nil
        cartToPhone = nil
        invitation = nil
        attemptCredential = nil
        credentialBeforeAttempt = nil
        credentialWriteFailed = false
        isConnected = false
        if let message { pairingError = message }
    }
}
