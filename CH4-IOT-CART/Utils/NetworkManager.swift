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
    /// Where the last change stands: the cart's refusal, or the phone's own refusal to send it. The scanner shows it
    /// and clears it.
    @Published private(set) var commandError: String?
    /// The typed reason the last send never reached the cart, so a screen can branch without parsing `commandError`.
    /// Nil once a command goes out.
    @Published private(set) var commandSendError: CartCommandSendError?
    /// What the phone is still waiting on for this cart, so a screen can show progress and so a second command is
    /// refused rather than queued behind it. Cleared once the cart settles the command.
    @Published private(set) var commandProgress: CartCommandProgress?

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
    /// The last command put on the wire, kept whole so a retry reuses its id, its `expectedRevision` and its origin. A
    /// different command with the same id is refused by the cart as different content, so a retry has to be
    /// byte-for-byte the command it retries. Persisted while it is open, so a relaunch can still settle it.
    private var lastCommand: SentCommand?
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
        restoreSentCommand()
    }

    /// Brings back the command the phone had not settled when it quit. A relaunch then behaves like a reconnect: the
    /// same id can be retried and the cart's journal settles it, while a fresh command to that cart and session waits.
    ///
    /// Nothing can deliver the result an open command was waiting for, so it is restored as unresolved even when the
    /// stored record still says it was awaiting one: the cart may or may not hold the change, and only a retry says
    /// which.
    private func restoreSentCommand() {
        guard var restored = SentCommandStore.load() else { return }
        if restored.state == .awaitingResult {
            restored.state = .unresolved
            SentCommandStore.save(restored)
        }
        lastCommand = restored
        commandProgress = .unresolved(commandID: restored.command.id)
        commandSendError = .unresolvedCommand(commandID: restored.command.id)
        commandError = commandSendError?.message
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

    /// Applies the cart's answer to the command the phone sent. Only the id the phone is waiting on settles anything.
    ///
    /// `.applied` and `.duplicate` both mean the cart holds the change exactly once, and `.rejected` means it holds none
    /// of it because the cart refused it: all three settle the command, so a fresh change is allowed again.
    /// `.unavailable` does not, because the cart may have applied the change and only failed to read its own cart
    /// afterwards. That command stays unresolved, and only a retry of the same id can say which it was.
    private func receive(_ result: CartCommandResultMessage) {
        if let snapshot = result.snapshot { cartSnapshot = snapshot }
        guard let sent = lastCommand, result.commandID == sent.command.id else { return }
        switch result.outcome {
        case .applied, .duplicate:
            settle(unresolved: false)
            commandError = nil
            commandSendError = nil
        case .rejected(let reason):
            settle(unresolved: false)
            commandError = reason.shopperMessage
        case .unavailable:
            settle(unresolved: true)
            commandError = "The cart could not confirm that change. Retry it to find out whether it took."
        }
    }

    /// Settles the last command. `unresolved` keeps it as the one thing this cart owes an answer for: the cart may or
    /// may not hold the change, so a fresh command stays refused until a retry of this same id settles it. Either way
    /// the stored record follows, so a relaunch reads what this launch knows.
    private func settle(unresolved: Bool) {
        guard let sent = lastCommand else {
            commandProgress = nil
            SentCommandStore.save(nil)
            return
        }
        lastCommand?.state = unresolved ? .unresolved : .settled
        SentCommandStore.save(lastCommand)
        commandProgress = unresolved ? .unresolved(commandID: sent.command.id) : nil
    }

    /// Re-derives what this connection owes the cart. A command retained from another cart or another session is kept
    /// only so a retry of it can be refused with the reason; this connection owes nothing for it.
    private func refreshCommandProgress() {
        guard let lastCommand, let cart = connectedCart, wasSentHere(lastCommand, to: cart) else {
            commandProgress = nil
            // Being told to retry a command this cart never received would be advice the shopper cannot take.
            if case .unresolvedCommand = commandSendError {
                commandSendError = nil
                commandError = nil
            }
            return
        }
        commandProgress = lastCommand.isUnresolved ? .unresolved(commandID: lastCommand.command.id) : nil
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
        // A command whose result went missing on an earlier connection still has to be settled here, but only if this
        // is the same cart and session it was sent to; otherwise it belongs to a cart this connection is not.
        refreshCommandProgress()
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

    /// The cart and session this connection authenticated itself as: the challenge it answered, whose session id and
    /// salts the ack's proof signs, and whose cart id the phone matched against the cart it meant to reach. Nil before
    /// the handshake finishes.
    private var connectedCart: (peerID: UUID, sessionID: UUID)? {
        guard isConnected, let challenge else { return nil }
        return (challenge.cartPeerID, challenge.sessionID)
    }

    /// True when `sent` went to the cart and session this connection is talking to.
    private func wasSentHere(_ sent: SentCommand, to cart: (peerID: UUID, sessionID: UUID)) -> Bool {
        sent.cartPeerID == cart.peerID && sent.sessionID == cart.sessionID
    }

    /// Sends one change to the cart on the sealed channel.
    ///
    /// `expectedRevision` comes from the last snapshot the cart published, because the cart refuses a command built
    /// against a cart it has moved past. Returns the id of the command now in flight, or nil when the phone refused
    /// to send it: `commandError` and `commandSendError` then say why. Nothing is queued, so a second command is
    /// refused while one awaits its result, and a fresh command is refused while this cart may already hold the last
    /// one.
    @discardableResult
    func send(_ kind: CartCommandKind) -> UUID? {
        guard let cart = connectedCart else { return refuse(.notConnected) }
        guard let snapshot = cartSnapshot else { return refuse(.noSnapshot) }
        if let lastCommand, lastCommand.isUnresolved, wasSentHere(lastCommand, to: cart) {
            return refuse(.unresolvedCommand(commandID: lastCommand.command.id))
        }
        return transmit(CartCommand(expectedRevision: snapshot.revision, kind: kind), to: cart)
    }

    /// Sends the last command again, with the id and `expectedRevision` it already carried. This is the only way to
    /// settle a command whose result went missing: the cart answers it from its journal with `.duplicate` and the
    /// receipt it already has instead of applying the change twice, or applies it now if it never landed. Only a
    /// shopper's action calls this, and it is refused when the last command went to another cart or another session,
    /// where its id means nothing and retrying it could apply it to a cart it never belonged to.
    @discardableResult
    func retryLastCommand() -> UUID? {
        guard let cart = connectedCart else { return refuse(.notConnected) }
        guard let lastCommand else { return refuse(.noCommandToRetry) }
        guard lastCommand.cartPeerID == cart.peerID else {
            return refuse(.commandSentToAnotherCart(cartPeerID: lastCommand.cartPeerID))
        }
        guard lastCommand.sessionID == cart.sessionID else {
            return refuse(.commandSentInAnotherSession(sessionID: lastCommand.sessionID))
        }
        return transmit(lastCommand.command, to: cart)
    }

    /// Seals one command with the phone's stream and puts it on the wire. The stream only advances on success, so a
    /// failed seal leaves the counter where it was and the next send is still ordered.
    private func transmit(_ command: CartCommand, to cart: (peerID: UUID, sessionID: UUID)) -> UUID? {
        if case .awaitingResult(let commandID) = commandProgress { return refuse(.commandInFlight(commandID: commandID)) }
        guard let connection, var stream = phoneToCart else { return refuse(.notConnected) }
        guard let plaintext = try? CartMessageFraming.encode(.command(command)),
              let sealed = try? stream.seal(plaintext),
              let frame = try? CartSealedFraming.encode(sealed) else { return refuse(.notConnected) }
        phoneToCart = stream
        connection.send(content: frame, completion: .contentProcessed { error in
            if let error { print("Companion command send failed: \(error)") }
        })
        lastCommand = SentCommand(command: command, cartPeerID: cart.peerID, sessionID: cart.sessionID, state: .awaitingResult)
        // Stored before the seal leaves the phone: a command that may reach the cart has to outlive this launch, or a
        // relaunch could only recover by sending a fresh one that applies it twice.
        SentCommandStore.save(lastCommand)
        commandProgress = .awaitingResult(commandID: command.id)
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
        // A result can no longer arrive on this connection, so a command that was awaiting one becomes unresolved
        // rather than failed: the cart may have applied it and only the answer was lost. The command itself is kept,
        // so a same-id retry after a reconnect still gets the cart's original answer.
        if case .awaitingResult = commandProgress { settle(unresolved: true) }
        isConnected = false
        if let message { pairingError = message }
    }
}

/// A command that was sealed and sent, with the cart and session it went to. The origin is part of the record
/// because a retry is only meaningful in the connection the command was sent on: the same id in another cart's
/// journal is a different command, and the same id in another session has no receipt to answer it.
private struct SentCommand: Codable {
    /// Where the command stands.
    enum State: String, Codable {
        /// Sealed and on the wire; the cart has not answered yet.
        case awaitingResult
        /// The cart may or may not hold the change. Only a retry of this id settles it.
        case unresolved
        /// The cart answered: applied, duplicate or rejected. The phone owes nothing, so nothing stays stored.
        case settled
    }

    let command: CartCommand
    let cartPeerID: UUID
    let sessionID: UUID
    var state: State

    var isUnresolved: Bool { state == .unresolved }
}

/// Remembers one open command across launches, in `UserDefaults` rather than the cart's database: it is the phone's
/// memory of what it sent, not cart state, and holds nothing secret beyond a command id and product ids.
private enum SentCommandStore {
    private static let key = "smartcart_sent_command"

    /// The stored record, or nil when there is none, it was settled, or it cannot be read.
    ///
    /// An undecodable record is dropped on the spot. It cannot be turned into a retry, so honouring it could only
    /// block every command the phone ever sends, with no path back; dropping it keeps the cart usable and the shopper
    /// still sees the cart's own state before acting.
    static func load(from defaults: UserDefaults = .standard) -> SentCommand? {
        guard let data = defaults.data(forKey: key) else { return nil }
        guard let record = try? JSONDecoder().decode(SentCommand.self, from: data), record.state != .settled else {
            defaults.removeObject(forKey: key)
            return nil
        }
        return record
    }

    /// Replaces the record, or clears it when the command is settled or there is none.
    static func save(_ record: SentCommand?, to defaults: UserDefaults = .standard) {
        guard let record, record.state != .settled, let data = try? JSONEncoder().encode(record) else {
            defaults.removeObject(forKey: key)
            return
        }
        defaults.set(data, forKey: key)
    }
}

/// Where the last command the phone sent stands, for a screen that shows progress and for the guards that keep two
/// commands off one cart revision.
enum CartCommandProgress: Equatable {
    /// Sealed and on the wire, waiting for the cart's answer.
    case awaitingResult(commandID: UUID)
    /// The cart may or may not hold the change: the result never arrived, or the cart could not read its own cart after
    /// attempting it. A fresh command stays refused while this one is open, because it would be applied on top of a
    /// cart whose contents are unknown; only a retry of this same command id settles it.
    case unresolved(commandID: UUID)
}

/// Why the phone refused to put a command on the wire. These are local refusals: nothing was sealed, so the cart
/// never saw the command.
enum CartCommandSendError: Error, Equatable {
    /// No snapshot has arrived yet, so the phone does not know which cart revision to expect.
    case noSnapshot
    /// Another command is awaiting its result. Sending a second one would race two commands over one revision.
    case commandInFlight(commandID: UUID)
    /// An earlier command may or may not be in the cart, so sending a fresh one would build on an unknown cart. Retry
    /// that command instead, which settles it as applied, duplicate or rejected.
    case unresolvedCommand(commandID: UUID)
    /// The retained command was sent to another cart, where retrying it could apply it to the wrong cart.
    case commandSentToAnotherCart(cartPeerID: UUID)
    /// The retained command was sent in another session, so this cart holds no receipt to answer it with.
    case commandSentInAnotherSession(sessionID: UUID)
    /// The sealed channel is gone.
    case notConnected
    /// No command was sent on this connection, so there is nothing to retry.
    case noCommandToRetry

    var message: String {
        switch self {
        case .noSnapshot: "The cart has not sent its contents yet. Try again in a moment."
        case .commandInFlight: "The cart is still answering the last change."
        case .unresolvedCommand: "The cart may not have applied the last change. Retry it to find out."
        case .commandSentToAnotherCart: "The last change was sent to another cart."
        case .commandSentInAnotherSession: "The last change was sent in an earlier session."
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
