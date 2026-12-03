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

/// The phone's side of the pairing transport: browse for the cart, run the handshake, keep the credential the cart
/// only acks after a human confirmed it, then send cart commands on the authenticated channel. All work runs on the
/// main queue.
final class CompanionClient: ObservableObject {
    @Published private(set) var isConnected = false
    /// A pairing failure worth showing on the scanner. Never carries a secret.
    @Published private(set) var pairingError: String?

    @Published var shoppingListItems: [ShoppingListItem] = []
    /// The cart's last published state. The cart sends it right after every establishment, so a reconnect
    /// shows the cart without waiting for the next change.
    @Published private(set) var cartSnapshot: CartSnapshot?
    /// Why the last change did not take: the cart's refusal, or the phone's own refusal to send it. The scanner
    /// shows it and clears it.
    @Published private(set) var commandError: String?
    /// The typed reason the last send never reached the cart, so a screen can branch without parsing `commandError`.
    /// Nil once a command goes out.
    @Published private(set) var commandSendError: CartCommandSendError?
    /// The command the cart is answering, so a screen can show progress and so a second command is refused rather
    /// than queued behind it.
    @Published private(set) var inFlightCommandID: UUID?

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
    /// Splits reads into outer frames without reading their payloads, so one read can hold a plaintext ack
    /// followed by the cart's first sealed snapshot.
    private var frameDecoder = CartOuterFrameDecoder()
    private var challenge: CartChallenge?
    private var hello: CartHello?
    private var phoneToCart: CartAuthenticatedStream?
    private var cartToPhone: CartAuthenticatedStream?
    /// The last command put on the wire, kept whole (its id and its `expectedRevision`) so a retry reuses both. A
    /// different command with the same id is refused by the cart as different content, so a retry has to be
    /// byte-for-byte the command it retries.
    private var lastCommand: CartCommand?
    /// The credential this attempt wrote, and what it replaced, kept until the attempt settles so a
    /// rollback is all or nothing. Also records whether the hello went out, because a hello that may
    /// have reached the cart means the cart may have committed.
    private struct ProvisionalPairing {
        let credential: PairingCredential
        let credentialBefore: PairingCredential?
        let cartPeerBefore: UUID?
        var helloWasSent = false
    }
    private var provisional: ProvisionalPairing?
    /// The cart identity this attempt is pairing with, written before the hello so a crash between
    /// the hello and the ack leaves a pair that can still reconnect.
    private var attemptCartPeerID: UUID?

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

    /// One outer frame per step. Plaintext frames carry the handshake only, and the frame that establishes
    /// switches the rest of the same read to sealed decoding: the cart confirms and publishes the cart back to
    /// back, so reading a whole read as one kind would misparse whichever frames came second.
    private func receive(_ data: Data, attempt: UUID) {
        guard isCurrent(attempt) else { return }
        let frames: [Data]
        do {
            frames = try frameDecoder.feed(data)
        } catch {
            failAttempt("The cart sent an unreadable frame.", attempt: attempt)
            return
        }
        for frame in frames {
            guard isCurrent(attempt) else { return }
            if cartToPhone != nil {
                receiveSealed(frame, attempt: attempt)
            } else {
                receivePlaintext(frame, attempt: attempt)
            }
        }
    }

    private func receivePlaintext(_ frame: Data, attempt: UUID) {
        let message: CartProtocolMessage
        do {
            message = try CartMessageFraming.decodeBody(frame)
        } catch {
            failAttempt("The cart sent an unreadable reply.", attempt: attempt)
            return
        }
        if case .challenge(let value) = message, machine == nil {
            // The cart names the session in its challenge, so the phone needs no stored session id.
            challenge = value
            let newMachine = makeMachine(for: value)
            machine = newMachine
            // Persisted before the hello goes out, so a lost ack or a crash after the cart
            // confirmed cannot leave a bound cart and a phone that cannot recover. A phone that
            // cannot remember the pairing must not tell the cart it is pairing.
            guard preparePairing(for: newMachine) else {
                failAttempt(pairingError ?? "Could not store the pairing credential.", attempt: attempt)
                return
            }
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
            if hello != nil { provisional?.helloWasSent = true }
            if case .established = active.state { establish() }
        } catch let error as CartHandshakeError {
            failAttempt(error == .expired ? "This pairing code has expired." : "The cart rejected the pairing.", attempt: attempt)
        } catch {
            failAttempt("The cart sent an unreadable reply.", attempt: attempt)
        }
    }

    private func receiveSealed(_ frame: Data, attempt: UUID) {
        let plaintext: Data
        do {
            // Authenticated and replay-checked; the stream only advances a counter on success.
            guard let opened = try cartToPhone?.open(frame) else { return }
            plaintext = opened
        } catch {
            failAttempt("The cart connection failed authentication.", attempt: attempt)
            return
        }
        let message: CartProtocolMessage
        do {
            message = try CartMessageFraming.decode(plaintext)
        } catch {
            failAttempt("The cart sent an unreadable frame.", attempt: attempt)
            return
        }
        switch message {
        case .snapshot(let snapshot):
            cartSnapshot = snapshot
        case .commandResult(let result):
            receive(result)
        case .error(let remote):
            failAttempt(remote.message, attempt: attempt)
        default:
            // The cart publishes snapshots and answers commands; nothing else travels sealed.
            failAttempt("The cart sent an unexpected reply.", attempt: attempt)
        }
    }

    /// Applies the cart's answer to the command the phone sent. `.applied` and `.duplicate` both mean the cart holds
    /// the change exactly once, so both clear the error; a rejection is shown and is never retried here, because a
    /// retry is the shopper's decision.
    private func receive(_ result: CartCommandResultMessage) {
        if let snapshot = result.snapshot { cartSnapshot = snapshot }
        if inFlightCommandID == result.commandID { inFlightCommandID = nil }
        switch result.outcome {
        case .applied, .duplicate:
            commandError = nil
            commandSendError = nil
        case .rejected(let reason):
            commandError = reason.shopperMessage
        case .unavailable:
            commandError = "The cart could not apply that change. Try again."
        }
    }

    // MARK: - Handshake state

    private func makeMachine(for challenge: CartChallenge) -> CartConnectionMachine {
        // A scanned QR pairs anew with the invitation secret; only a reconnect signs with the
        // stored credential, which also tells the cart which peer is returning.
        let credential = invitation == nil ? credentialStore.load() : nil
        let cartPeerID = invitation?.cartPeerID ?? boundCartPeerID ?? challenge.cartPeerID
        attemptCartPeerID = cartPeerID
        return CartConnectionMachine(
            role: .phone,
            sessionID: challenge.sessionID,
            cartPeerID: cartPeerID,
            invitation: invitation,
            credential: credential,
            peerID: credential?.peerID
        )
    }

    /// Writes the provisional credential and the cart it belongs to before the hello is sent.
    /// False means the phone cannot remember this pairing, so the cart must not be told about it.
    private func preparePairing(for active: CartConnectionMachine) -> Bool {
        guard provisional == nil else { return true }
        let existing = credentialStore.load()
        guard let secret = invitation?.secret ?? existing?.secret, let cartPeerID = attemptCartPeerID else {
            pairingError = "Could not store the pairing credential."
            return false
        }
        let credential = PairingCredential(peerID: active.peerID, secret: secret)
        do {
            try credentialStore.save(credential)
        } catch {
            pairingError = "Could not store the pairing credential."
            return false
        }
        // Both halves are written before the hello: a crash after it must not split them.
        provisional = ProvisionalPairing(credential: credential, credentialBefore: existing, cartPeerBefore: boundCartPeerID)
        boundCartPeerID = cartPeerID
        return true
    }

    /// A verified ack means the cart holds the same secret, so the provisional write becomes the record.
    private func establish() {
        guard let active = machine, case .established = active.state else { return }
        guard let provisional else {
            // Without a stored credential the phone cannot come back, so it must not claim the cart either.
            pairingError = "Could not store the pairing credential."
            return
        }
        deriveStreams(using: provisional.credential.secret)
        self.provisional = nil
        // The cart publishes its cart on the sealed stream right after the ack, so whatever a previous
        // connection showed is stale from here on.
        cartSnapshot = nil
        isConnected = true
    }

    /// Settles a provisional write before the attempt state is cleared. A standalone failure can be
    /// undone; anything that may have reached the cart is kept as is, both halves together, and the
    /// authenticated reconnect decides the outcome.
    private func settleProvisional() {
        guard let provisional else { return }
        defer { self.provisional = nil }
        guard !provisional.helloWasSent, !isConnected else { return }
        do {
            if let before = provisional.credentialBefore {
                try credentialStore.save(before)
            } else {
                try credentialStore.delete()
            }
        } catch {
            // The credential rollback failed, so the new credential is still stored. Keep the matching
            // cart identity rather than pairing the old cart with a credential it never issued.
            pairingError = "Could not undo the pairing credential."
            return
        }
        boundCartPeerID = provisional.cartPeerBefore
    }

    /// Phone frames are keyed by the phone's salt, cart frames by the cart's: each direction has
    /// its own derived key. The machine has already checked both salts are 32 bytes.
    private func deriveStreams(using secret: Data) {
        guard phoneToCart == nil, let hello, let challenge else { return }
        phoneToCart = try? CartAuthenticatedStream(invitationSecret: secret, connectionSalt: hello.phoneSalt, direction: .phoneToCart)
        cartToPhone = try? CartAuthenticatedStream(invitationSecret: secret, connectionSalt: challenge.cartSalt, direction: .cartToPhone)
    }

    // MARK: - Sending

    /// Sends one change to the cart on the sealed channel.
    ///
    /// `expectedRevision` comes from the last snapshot the cart published, because the cart refuses a command built
    /// against a cart it has moved past. Returns the id of the command now in flight, or nil when the phone refused
    /// to send it: `commandError` and `commandSendError` then say why. Nothing is queued, so a second command is
    /// refused outright while one awaits its result rather than racing it over one revision.
    @discardableResult
    func send(_ kind: CartCommandKind) -> UUID? {
        guard let snapshot = cartSnapshot else { return refuse(.noSnapshot) }
        return transmit(CartCommand(expectedRevision: snapshot.revision, kind: kind))
    }

    /// Sends the last command again, with the id and `expectedRevision` it already carried. A command the cart applied
    /// but never answered comes back as `.duplicate` with the receipt it already has, so retrying can never apply the
    /// change twice. Only a shopper's action calls this, and only after a result went missing: a command the cart
    /// refused stays refused, and the fix is a fresh `send` with the revision the rejection brought back.
    @discardableResult
    func retryLastCommand() -> UUID? {
        guard let lastCommand else { return refuse(.noCommandToRetry) }
        return transmit(lastCommand)
    }

    /// Seals one command with the phone's stream and puts it on the wire. The stream only advances on success, so a
    /// failed seal leaves the counter where it was and the next send is still ordered.
    private func transmit(_ command: CartCommand) -> UUID? {
        if let inFlightCommandID { return refuse(.commandInFlight(commandID: inFlightCommandID)) }
        guard isConnected, let connection, var stream = phoneToCart else { return refuse(.notConnected) }
        guard let plaintext = try? CartMessageFraming.encode(.command(command)),
              let sealed = try? stream.seal(plaintext),
              let frame = try? CartSealedFraming.encode(sealed) else { return refuse(.notConnected) }
        phoneToCart = stream
        connection.send(content: frame, completion: .contentProcessed { error in
            if let error { print("Companion command send failed: \(error)") }
        })
        lastCommand = command
        inFlightCommandID = command.id
        commandError = nil
        commandSendError = nil
        return command.id
    }

    /// Records a refusal. Nothing was sealed, so the cart never sees these commands and nothing needs undoing.
    private func refuse(_ reason: CartCommandSendError) -> UUID? {
        commandSendError = reason
        commandError = reason.message
        return nil
    }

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

    /// Ends the attempt that produced this callback. The transport settles the provisional write
    /// before it clears the attempt state, and stale attempts are ignored.
    private func failAttempt(_ message: String?, attempt: UUID) {
        guard isCurrent(attempt) else { return }
        resetTransport(message: message)
    }

    private func resetTransport(message: String?) {
        // Settle first: clearing attempt state without settling would pair a provisional write with
        // the next attempt's or an older remembered cart.
        settleProvisional()
        connection?.stateUpdateHandler = nil
        connection?.cancel()
        connection = nil
        browser?.cancel()
        browser = nil
        attemptID = nil
        machine = nil
        frameDecoder = CartOuterFrameDecoder()
        challenge = nil
        hello = nil
        phoneToCart = nil
        cartToPhone = nil
        invitation = nil
        attemptCartPeerID = nil
        cartSnapshot = nil
        // A result can no longer arrive for the command that was in flight, so it stops blocking new sends. The
        // command itself is kept: after a reconnect a retry of it still gets the cart's original answer.
        inFlightCommandID = nil
        isConnected = false
        if let message { pairingError = message }
    }
}

/// Why the phone refused to put a command on the wire. These are local refusals: nothing was sealed, so the cart
/// never saw the command.
enum CartCommandSendError: Error, Equatable {
    /// No snapshot has arrived yet, so the phone does not know which cart revision to expect.
    case noSnapshot
    /// Another command is awaiting its result. Sending a second one would race two commands over one revision.
    case commandInFlight(commandID: UUID)
    /// The sealed channel is gone.
    case notConnected
    /// No command was sent on this connection, so there is nothing to retry.
    case noCommandToRetry

    var message: String {
        switch self {
        case .noSnapshot: "The cart has not sent its contents yet. Try again in a moment."
        case .commandInFlight: "The cart is still answering the last change."
        case .notConnected: "The cart is not connected."
        case .noCommandToRetry: "There is no change to retry."
        }
    }
}

extension CartCommandRejectionReason {
    /// What the phone tells the shopper when the cart refuses a change. The reasons are the cart's own vocabulary, so
    /// the text only says what the shopper can do about them.
    var shopperMessage: String {
        switch self {
        case .unknownProduct: "The cart does not sell this product."
        case .quantityOutOfRange: "That quantity is not allowed."
        case .quantityExceedsLimit: "That is more than one line of this product may hold."
        case .wouldGoNegative: "The cart holds fewer than that."
        case .staleRevision: "The cart changed. Check it and try again."
        case .duplicateIDWithDifferentContent: "That change was already used for another one. Try again."
        case .cartFull: "The cart is full."
        case .arithmeticOverflow: "The cart could not work out that total."
        }
    }
}
