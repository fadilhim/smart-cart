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
    /// A shopper-facing warning that the phone lost the record of what it last sent this cart, so the cart may hold a
    /// change the phone cannot name or retry. Scoped to the connected cart and never a lockout.
    @Published private(set) var commandWarning: String?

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
    /// The last command put on the wire on this connection, kept whole so a retry reuses its id, its `expectedRevision`
    /// and its origin. A different command with the same id is refused by the cart as different content, so a retry
    /// has to be byte-for-byte the command it retries.
    private var lastCommand: SentCommand?
    /// Every command the phone has sent and not settled, by the cart and session it went to. Restored on launch, and
    /// never dropped to make room for another cart's command: each entry is a change the cart may already hold, so
    /// losing one silently is how a phone ends up applying the same change twice.
    private var pendingCommands: [SentCommand.Key: SentCommand] = [:]
    /// Carts with a stored record the phone cannot read, and whether one such file could not even be attributed to a
    /// cart. Both only decide whether `commandWarning` is shown; neither refuses a command.
    private var unreadableSentCommandCarts: Set<UUID> = []
    private var hasUnscopedUnreadableSentCommand = false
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
        restoreSentCommands()
    }

    /// Brings back every command the phone had not settled when it quit, keeping each one tied to the cart and session
    /// it went to. A relaunch then behaves like a reconnect for each of them: the same id can be retried and the cart's
    /// journal settles it, while a fresh command to that cart and session waits.
    ///
    /// Nothing can deliver the result an open command was waiting for, so it is restored as unresolved even when the
    /// stored record still says it was awaiting one: the cart may or may not hold the change, and only a retry says
    /// which. A record the phone cannot read leaves a warning for its cart instead of a lockout.
    private func restoreSentCommands() {
        let loaded = SentCommandStore.load()
        pendingCommands = loaded.records.mapValues { stored in
            guard stored.state == .awaitingResult else { return stored }
            var record = stored
            record.state = .unresolved
            // The record is already on disk, so a failed rewrite changes nothing: `load` maps it back to unresolved.
            try? SentCommandStore.save(record)
            return record
        }
        unreadableSentCommandCarts = loaded.unreadableCarts
        hasUnscopedUnreadableSentCommand = loaded.hasUnreadableFileWithoutCart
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
            let stuck = settleResolved()
            commandSendError = stuck
            commandError = stuck?.message
        case .rejected(let reason):
            // A refusal settles the command too: the cart applied none of it. The reason is only shown when the phone
            // managed to drop its own record of it, because a record that will not go away needs the shopper's retry.
            let stuck = settleResolved()
            commandSendError = stuck
            commandError = stuck?.message ?? reason.shopperMessage
        case .unavailable:
            settleUnresolved()
            commandError = "The cart could not confirm that change. Retry it to find out whether it took."
        }
    }

    /// Records that the cart answered the last command, and makes the phone's own record go away just as durably.
    /// Returns why it could not, or nil once nothing is owed.
    ///
    /// A delete that cannot be confirmed keeps the obligation: the same id has to be retried, because a fresh command
    /// would be applied on top of a cart the phone cannot vouch for.
    private func settleResolved() -> CartCommandSendError? {
        guard let sent = lastCommand else {
            commandProgress = nil
            return nil
        }
        do {
            try SentCommandStore.delete(sent.key)
        } catch {
            lastCommand?.state = .unresolved
            pendingCommands[sent.key] = lastCommand
            commandProgress = .unresolved(commandID: sent.command.id)
            return .commandRecordStuck
        }
        pendingCommands[sent.key] = nil
        lastCommand?.state = .settled
        commandProgress = nil
        return nil
    }

    /// Keeps the last command as the one thing this cart owes an answer for: the cart may or may not hold the change,
    /// so a fresh command stays refused until a retry of this same id settles it. The stored record is kept in step, so
    /// a relaunch reads the same thing.
    private func settleUnresolved() {
        guard let sent = lastCommand else {
            commandProgress = nil
            return
        }
        var record = sent
        record.state = .unresolved
        // The record on disk already restores as unresolved, so a failed rewrite loses nothing; what the guard and the
        // screen read is the in-memory state, set below either way.
        try? SentCommandStore.save(record)
        pendingCommands[record.key] = record
        lastCommand?.state = .unresolved
        commandProgress = .unresolved(commandID: sent.command.id)
    }

    /// Re-derives what this connection owes the cart, from the record stored for this exact cart and session: that is
    /// the only command a retry here can settle. A record for another cart or another session is not this
    /// connection's business, so neither its progress nor its advice is shown here.
    private func refreshCommandProgress() {
        guard let cart = connectedCart else {
            commandProgress = nil
            return
        }
        let key = SentCommand.Key(cartPeerID: cart.peerID, sessionID: cart.sessionID)
        if let pending = pendingCommands[key] {
            lastCommand = pending
            commandProgress = .unresolved(commandID: pending.command.id)
            commandSendError = .unresolvedCommand(commandID: pending.command.id)
            commandError = commandSendError?.message
        } else {
            commandProgress = nil
            if case .unresolvedCommand = commandSendError {
                commandSendError = nil
                commandError = nil
            }
        }
        // A record the phone could not read cannot become a retry, so it is a warning rather than a lockout, and only
        // for the cart it belongs to: the shopper checks that cart before repeating the change, and other carts are
        // untouched.
        let unreadable = unreadableSentCommandCarts.contains(cart.peerID) || hasUnscopedUnreadableSentCommand
        commandWarning = unreadable ? "This phone could not read what it last sent this cart. Check the cart before repeating a change." : nil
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
        let key = SentCommand.Key(cartPeerID: cart.peerID, sessionID: cart.sessionID)
        if let pending = pendingCommands[key] {
            return refuse(.unresolvedCommand(commandID: pending.command.id))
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

    /// Seals one command and writes it down before it can reach the cart: the record is what makes a same-id retry
    /// possible after a crash, so it has to be durable while the phone still has an id to settle. A command whose
    /// record cannot be written is not sent at all.
    ///
    /// Order: seal in a copy of the stream, write and sync the record, and only then advance the real stream and hand
    /// the frame to the connection. A refusal therefore costs nothing: the stream has not moved and no obligation was
    /// recorded.
    private func transmit(_ command: CartCommand, to cart: (peerID: UUID, sessionID: UUID)) -> UUID? {
        if case .awaitingResult(let commandID) = commandProgress { return refuse(.commandInFlight(commandID: commandID)) }
        guard let connection, var stream = phoneToCart else { return refuse(.notConnected) }
        guard let plaintext = try? CartMessageFraming.encode(.command(command)),
              let sealed = try? stream.seal(plaintext),
              let frame = try? CartSealedFraming.encode(sealed) else { return refuse(.notConnected) }

        let record = SentCommand(
            command: command,
            cartPeerID: cart.peerID,
            sessionID: cart.sessionID,
            state: .awaitingResult
        )
        do {
            try SentCommandStore.save(record)
        } catch SentCommandStore.Failure.tooManyRecords {
            return refuse(.tooManyUnsettledCommands)
        } catch {
            return refuse(.commandNotRecorded)
        }

        pendingCommands[record.key] = record
        lastCommand = record
        phoneToCart = stream
        commandProgress = .awaitingResult(commandID: command.id)
        commandError = nil
        commandSendError = nil
        connection.send(content: frame, completion: .contentProcessed { error in
            if let error { print("Companion command send failed: \(error)") }
        })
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
        // rather than failed: the cart may have applied it and only the answer was lost. The record stays on disk and in
        // memory, so a same-id retry after a reconnect still gets the cart's original answer.
        if case .awaitingResult = commandProgress { settleUnresolved() }
        isConnected = false
        if let message { pairingError = message }
    }
}

/// A command the phone has sent and not settled, with the cart and session it went to. The origin is part of the
/// record because a retry is only meaningful in the connection the command was sent on: the same id in another cart's
/// journal is a different command, and the same id in another session has no receipt to answer it.
private struct SentCommand: Codable {
    /// Where the command stands.
    enum State: String, Codable {
        /// Sealed and on the wire; the cart has not answered yet.
        case awaitingResult
        /// The cart may or may not hold the change. Only a retry of this id settles it.
        case unresolved
        /// The cart answered. Nothing is owed, so nothing stays stored.
        case settled
    }

    /// Which cart and session a record belongs to. Records are keyed by it so one cart's obligation is never erased by
    /// a command sent to another.
    struct Key: Hashable {
        let cartPeerID: UUID
        let sessionID: UUID
    }

    let command: CartCommand
    let cartPeerID: UUID
    let sessionID: UUID
    var state: State

    var key: Key { Key(cartPeerID: cartPeerID, sessionID: sessionID) }
}

/// Stores the commands the phone must settle, one file per cart and session under Application Support.
///
/// A file rather than `UserDefaults`: the record has to be durably on disk before the command is transmitted, and
/// `UserDefaults` gives no acknowledged durable-write boundary to wait for. Each write is atomic, so a launch reads a
/// whole record or none of it, and a delete is only believed once the file is confirmed gone.
private enum SentCommandStore {
    /// A phone that moved between a few carts without settling one. Settled records are deleted as they settle, so
    /// every file on disk is an open obligation and nothing may be evicted to make room: the cap refuses instead.
    static let maximumRecords = 8

    enum Failure: Error {
        /// The record could not be written, so the command must not be transmitted.
        case writeFailed
        /// The record could not be deleted, so the obligation has to be kept.
        case deleteFailed
        /// The phone already owes this many carts a change, and dropping one of those is not an option.
        case tooManyRecords
    }

    struct Loaded {
        var records: [SentCommand.Key: SentCommand] = [:]
        /// Carts whose stored record exists but cannot be read, so the phone cannot say what it last sent them.
        var unreadableCarts: Set<UUID> = []
        /// True when such a file could not even be attributed to a cart, so the warning cannot be scoped.
        var hasUnreadableFileWithoutCart = false
    }

    static let directoryName = "PendingCommands"
    /// One file per cart and session, named so an unreadable record still says which cart it belonged to.
    private static let fileNamePrefix = "pending-"
    private static let fileNameSuffix = ".json"

    /// The directory holding the records, created on first use. Nil only when the system offers no application support
    /// directory, which leaves the phone unable to send anything rather than sending unrecorded commands.
    private static var directory: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent(directoryName, isDirectory: true)
    }

    private static func fileURL(for key: SentCommand.Key) -> URL? {
        directory?.appendingPathComponent("\(fileNamePrefix)\(key.cartPeerID.uuidString)-\(key.sessionID.uuidString)\(fileNameSuffix)")
    }

    /// The key a file name carries, so an unreadable record can still be attributed to the cart it was sent to. The name
    /// is two hyphenated UUID strings joined by a hyphen: a UUID string is always 36 characters, so the shape is fixed.
    private static func key(fromFileName name: String) -> SentCommand.Key? {
        guard name.hasPrefix(fileNamePrefix), name.hasSuffix(fileNameSuffix) else { return nil }
        let core = name.dropFirst(fileNamePrefix.count).dropLast(fileNameSuffix.count)
        guard core.count == 73 else { return nil }
        guard let cartPeerID = UUID(uuidString: String(core.prefix(36))),
              let sessionID = UUID(uuidString: String(core.suffix(36))) else { return nil }
        return SentCommand.Key(cartPeerID: cartPeerID, sessionID: sessionID)
    }

    /// Every stored record, plus the carts whose record could not be read. An unreadable record stays in place: it is
    /// the only evidence that the phone ever owed that cart a change, and it cannot be turned into a retry.
    static func load() -> Loaded {
        var loaded = Loaded()
        guard let directory, let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else {
            return loaded
        }
        let decoder = JSONDecoder()
        for name in names {
            let url = directory.appendingPathComponent(name)
            guard let data = try? Data(contentsOf: url), let record = try? decoder.decode(SentCommand.self, from: data) else {
                // The phone cannot say what it last sent this cart, so the cart gets a warning rather than a lockout.
                if let key = key(fromFileName: name) {
                    loaded.unreadableCarts.insert(key.cartPeerID)
                } else {
                    loaded.hasUnreadableFileWithoutCart = true
                }
                continue
            }
            // A settled record left behind by a crash mid-delete is not an obligation, so it is cleared here.
            guard record.state != .settled else {
                try? FileManager.default.removeItem(at: url)
                continue
            }
            loaded.records[record.key] = record
        }
        return loaded
    }

    /// Writes the record atomically and lets the caller report a failure it must not send past.
    static func save(_ record: SentCommand) throws {
        guard record.state != .settled, let url = fileURL(for: record.key) else { throw Failure.writeFailed }
        let alreadyStored = FileManager.default.fileExists(atPath: url.path)
        guard alreadyStored || openRecordCount() < maximumRecords else { throw Failure.tooManyRecords }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(record).write(to: url, options: .atomic)
        } catch {
            throw Failure.writeFailed
        }
    }

    /// Deletes the record and confirms it is gone. A delete this cannot confirm throws, so the caller keeps the
    /// obligation instead of assuming the phone is clear.
    static func delete(_ key: SentCommand.Key) throws {
        guard let url = fileURL(for: key) else { throw Failure.deleteFailed }
        do {
            try FileManager.default.removeItem(at: url)
        } catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileNoSuchFileError {
            return
        } catch {
            throw Failure.deleteFailed
        }
        guard !FileManager.default.fileExists(atPath: url.path) else { throw Failure.deleteFailed }
    }

    private static func openRecordCount() -> Int {
        guard let directory, let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return 0 }
        return names.filter { $0.hasPrefix(fileNamePrefix) && $0.hasSuffix(fileNameSuffix) }.count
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
    /// The change could not be written down on this phone, so it was never sent. A command that might apply has to be
    /// recoverable by id, and an unrecorded one is not.
    case commandNotRecorded
    /// The cart answered, but this phone could not confirm its own record of the change is gone, so the change still
    /// has to be retried before anything else is applied on top of it.
    case commandRecordStuck
    /// The phone already owes several carts an unconfirmed change, so it will not take on another obligation without
    /// dropping one.
    case tooManyUnsettledCommands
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
        case .commandNotRecorded: "This phone could not save the change, so it was not sent."
        case .commandRecordStuck: "The cart answered, but this phone could not clear the change. Retry it to clear it."
        case .tooManyUnsettledCommands: "Another cart still has an unconfirmed change, so this one cannot be sent yet."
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
