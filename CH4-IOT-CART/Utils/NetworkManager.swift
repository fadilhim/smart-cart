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
    /// A shopper-facing warning that the phone cannot vouch for what it last sent this cart. Scoped to the connected
    /// cart and never a lockout.
    @Published private(set) var commandWarning: String?
    /// Changes sent to an earlier session of the connected cart. This session cannot retry them, so only a shopper can
    /// retire them, and retiring forfeits same-id recovery for them.
    @Published private(set) var obsoleteCommandIDs: [UUID] = []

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
    /// True when the store could not be read when the phone launched, so its contents are unknown rather than empty. The
    /// next send re-reads before transmitting anything.
    private var sentCommandStoreUnread = false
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
    ///
    /// A store that cannot be read at all is not an empty store: `sentCommandStoreUnread` keeps the phone from
    /// transmitting anything it could overwrite a real record with, and the next send re-reads first.
    private func restoreSentCommands() {
        let loaded = SentCommandStore.load()
        guard !loaded.isUnavailable else {
            sentCommandStoreUnread = true
            return
        }
        sentCommandStoreUnread = false
        pendingCommands = Self.normalised(loaded.records)
        unreadableSentCommandCarts = loaded.unreadableCarts
        hasUnscopedUnreadableSentCommand = loaded.hasUnreadableFileWithoutCart
    }

    /// Records read from disk with `awaitingResult` turned into `unresolved`: the result they were waiting for cannot
    /// arrive on a connection that is gone. The rewrite is a convenience, because `load` maps them the same way anyway.
    private static func normalised(_ records: [SentCommand.Key: SentCommand]) -> [SentCommand.Key: SentCommand] {
        records.mapValues { stored in
            guard stored.state == .awaitingResult else { return stored }
            var record = stored
            record.state = .unresolved
            try? SentCommandStore.save(record)
            return record
        }
    }

    /// Reads the store again when the launch read failed. Returns the refusal to report when it still fails, because
    /// sending on an unknown store could overwrite a record that is the only way to settle an earlier change.
    private func reloadSentCommandsIfUnread() -> CartCommandSendError? {
        guard sentCommandStoreUnread else { return nil }
        let loaded = SentCommandStore.load()
        guard !loaded.isUnavailable else { return .commandStoreUnavailable }
        sentCommandStoreUnread = false
        pendingCommands.merge(Self.normalised(loaded.records)) { _, restored in restored }
        unreadableSentCommandCarts.formUnion(loaded.unreadableCarts)
        hasUnscopedUnreadableSentCommand = hasUnscopedUnreadableSentCommand || loaded.hasUnreadableFileWithoutCart
        // What the phone now owes this cart has changed, and the retry surface reads `lastCommand` and
        // `commandProgress`: without this the screen would offer a retry that `retryLastCommand()` answers as nothing to
        // retry, until the next reconnect.
        refreshCommandProgress()
        return nil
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

    /// Records that the cart answered the last command, and tries to make the phone's own record go away too. Returns
    /// why it could not, or nil once nothing is owed.
    ///
    /// A delete that cannot be confirmed keeps the obligation, so the same id still has to be retried before a fresh
    /// command is applied on top of it. The record is rewritten as answered first, so this cart's next session can drop
    /// it: the command already reached a terminal outcome (applied, duplicate or rejected), and keeping it forever would
    /// burn the record cap.
    private func settleResolved() -> CartCommandSendError? {
        guard let sent = lastCommand else {
            commandProgress = nil
            return nil
        }
        do {
            try SentCommandStore.delete(sent.key)
        } catch {
            var record = sent
            record.state = .answered
            try? SentCommandStore.save(record)
            pendingCommands[record.key] = record
            lastCommand = record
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

        // A record whose command reached a terminal outcome is only left over because its delete failed. That outcome was
        // applied, duplicate or rejected: in all three the phone owes the cart nothing, so another session of the same
        // cart may drop the record.
        for record in pendingCommands.values
        where record.cartPeerID == cart.peerID && record.sessionID != cart.sessionID && record.isAnswered {
            if (try? SentCommandStore.delete(record.key)) != nil { pendingCommands[record.key] = nil }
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

        // Changes sent to an earlier session of this cart can never be replayed into this one, so they are offered for a
        // local decision rather than retried.
        obsoleteCommandIDs = pendingCommands.values
            .filter { $0.cartPeerID == cart.peerID && $0.sessionID != cart.sessionID }
            .map(\.command.id)
            .sorted { $0.uuidString < $1.uuidString }
        commandWarning = warning(for: cart)
    }

    /// What the shopper is told about this cart, or nil when the phone can vouch for everything it sent it. None of these
    /// states is a lockout: the cart stays usable either way, and every one of them names what to do next.
    private func warning(for cart: (peerID: UUID, sessionID: UUID)) -> String? {
        if sentCommandStoreUnread {
            return "This phone could not read its record of previously sent changes. Retry once phone storage is available, or verify the change on the iPad instead of repeating it."
        }
        if unreadableSentCommandCarts.contains(cart.peerID) || hasUnscopedUnreadableSentCommand {
            return "This phone could not read what it previously sent this cart. Check the cart on the iPad before repeating a change."
        }
        if !obsoleteCommandIDs.isEmpty {
            return "An earlier session of this cart has an unconfirmed change that cannot be retried here. Check the cart."
        }
        return nil
    }

    /// Retires the changes sent to an earlier session of this cart. They cannot be replayed into the current session, so
    /// this only forgets them: the phone forfeits same-id recovery for those changes, and the cart's own contents are
    /// what the shopper has to trust instead. Never applies to the current session's record, which is the retryable one.
    ///
    /// Returns false when a record could not be confirmed gone, in which case it stays on the list.
    @discardableResult
    func retireObsoleteSentCommands() -> Bool {
        guard let cart = connectedCart else { return false }
        var retired = true
        for record in pendingCommands.values where record.cartPeerID == cart.peerID && record.sessionID != cart.sessionID {
            do {
                try SentCommandStore.delete(record.key)
                pendingCommands[record.key] = nil
            } catch {
                retired = false
            }
        }
        refreshCommandProgress()
        return retired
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
    /// possible after the phone is killed, so it is written while the phone still has an id to settle. A command whose
    /// record cannot be written is not sent at all.
    ///
    /// Order: make sure the phone knows what it already owes, seal into a copy of the stream, write the record (atomic
    /// replacement; see `SentCommandStore` for exactly what that does and does not survive), and only then advance the
    /// real stream and hand the frame to the connection. A refusal therefore costs nothing: the stream has not moved and
    /// no obligation was recorded.
    private func transmit(_ command: CartCommand, to cart: (peerID: UUID, sessionID: UUID)) -> UUID? {
        if case .awaitingResult(let commandID) = commandProgress { return refuse(.commandInFlight(commandID: commandID)) }

        // A launch whose store read failed knows nothing about what it already owes, so it reads again before deciding.
        if let failure = reloadSentCommandsIfUnread() { return refuse(failure) }

        // One change per cart and session: a fresh command waits until the recorded one is settled.
        let key = SentCommand.Key(cartPeerID: cart.peerID, sessionID: cart.sessionID)
        if let pending = pendingCommands[key], pending.command.id != command.id {
            return refuse(.unresolvedCommand(commandID: pending.command.id))
        }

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
        } catch SentCommandStore.Failure.storeUnavailable {
            sentCommandStoreUnread = true
            return refuse(.commandStoreUnavailable)
        } catch SentCommandStore.Failure.recordHoldsAnotherCommand(let commandID) {
            return refuse(.commandRecordConflict(commandID: commandID))
        } catch {
            // `quarantineFailed` lands here too: an unreadable record that could not be moved aside is never overwritten.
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
        /// Sealed and handed to the connection; the cart has not answered.
        case awaitingResult
        /// The cart may or may not hold the change, and no answer has arrived. Only a retry of this id settles it.
        case unresolved
        /// The cart reached a terminal outcome for it (applied, duplicate or rejected), but the phone could not confirm
        /// its record was gone. Nothing is owed in the cart, so another session of the same cart may drop the record;
        /// this session retries the command until it can.
        case answered
        /// The cart answered and the record was removed. Never written to disk, only used in memory.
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
    var isAnswered: Bool { state == .answered }
}

/// Stores the commands the phone must settle, one file per cart and session under Application Support.
///
/// A file rather than `UserDefaults`, because the record has to be on disk before the command is transmitted and
/// `UserDefaults.set` returns without any statement about the disk.
///
/// What the write actually guarantees: `Data.write(options: .atomic)` writes a temporary file and renames it over the
/// old name, so a phone killed mid-write leaves either the whole old record or the whole new one, never a torn file. It
/// does not fsync, so a power loss right at that rename is not guaranteed to keep the newest record. That gap is
/// accepted for this app: the exposure is a change the cart may already hold whose id the phone no longer has, and the
/// alternative is an explicit fsync on every cart command for a shopping phone. A delete is different: it is only
/// believed once the file is confirmed gone, because keeping an obligation is recoverable and assuming it is gone is not.
private enum SentCommandStore {
    /// A phone that moved between a few carts without settling one. Settled records are deleted as they settle, and a
    /// record whose command reached a terminal outcome is dropped as soon as another session of that cart sees it, so
    /// nearly everything on disk is an open obligation. Nothing that is still owed is evicted to make room: the cap
    /// refuses instead. Quarantined evidence is bounded separately, by `maximumEvidenceFilesPerCart`.
    static let maximumRecords = 8

    /// Evidence files kept per cart. Not a limit on obligations, and never the newest one for a cart, so a cart that lost
    /// a record stays warned while a phone that keeps failing writes cannot fill its container with old quarantine files.
    static let maximumEvidenceFilesPerCart = 2

    enum Failure: Error {
        /// The record could not be written, so the command must not be transmitted.
        case writeFailed
        /// The record could not be deleted, so the obligation has to be kept.
        case deleteFailed
        /// An unreadable record could not be moved aside, so nothing may be written over it either.
        case quarantineFailed
        /// The store directory cannot be read or written at all, so the phone cannot know what it already owes.
        case storeUnavailable
        /// The phone already owes this many carts a change, and dropping one of those is not an option.
        case tooManyRecords
        /// This cart and session already holds a different change. Replacing it would drop the one id that can settle it.
        case recordHoldsAnotherCommand(commandID: UUID)
    }

    struct Loaded {
        var records: [SentCommand.Key: SentCommand] = [:]
        /// Carts whose stored record cannot be read, so the phone cannot say what it last sent them.
        var unreadableCarts: Set<UUID> = []
        /// True when such a file could not even be attributed to a cart, so the warning cannot be scoped.
        var hasUnreadableFileWithoutCart = false
        /// True when the directory itself could not be listed. That says nothing about what it holds, so it must not be
        /// mistaken for an empty store.
        var isUnavailable = false
    }

    static let directoryName = "PendingCommands"
    /// One file per cart and session, named so an unreadable record still says which cart it belonged to.
    private static let fileNamePrefix = "pending-"
    /// A record the phone could not decode, moved aside so the evidence outlives the next write for the same slot.
    private static let corruptFilePrefix = "corrupt-"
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

    /// The cart a stored file names, so a warning can be scoped to it. Pending and corrupt names both start with the
    /// cart's UUID string, which is always 36 characters.
    private static func cartID(fromStoredFileName name: String) -> UUID? {
        let core: Substring
        if name.hasPrefix(fileNamePrefix), name.hasSuffix(fileNameSuffix) {
            core = name.dropFirst(fileNamePrefix.count).dropLast(fileNameSuffix.count)
        } else if name.hasPrefix(corruptFilePrefix), name.hasSuffix(fileNameSuffix) {
            core = name.dropFirst(corruptFilePrefix.count).dropLast(fileNameSuffix.count)
        } else {
            return nil
        }
        guard core.count >= 36 else { return nil }
        return UUID(uuidString: String(core.prefix(36)))
    }

    /// Every stored record, plus the carts the phone cannot vouch for.
    ///
    /// Files are classified by name before anything is decoded, so only a canonical pending file can become an
    /// obligation: a `corrupt-` file is evidence about a cart and is never loaded as a command to settle, even if its
    /// bytes happen to decode.
    ///
    /// A directory that cannot be listed reports `isUnavailable` instead of an empty store: the caller must not treat
    /// unknown contents as no obligations.
    static func load() -> Loaded {
        var loaded = Loaded()
        guard let directory else { return Loaded(isUnavailable: true) }
        guard FileManager.default.fileExists(atPath: directory.path) else { return loaded }
        let names: [String]
        do {
            names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        } catch {
            return Loaded(isUnavailable: true)
        }
        let decoder = JSONDecoder()
        for name in names {
            let url = directory.appendingPathComponent(name)
            guard name.hasPrefix(fileNamePrefix), name.hasSuffix(fileNameSuffix) else {
                // Evidence only, but it still names the cart whose record the phone could not read.
                if name.hasPrefix(corruptFilePrefix), name.hasSuffix(fileNameSuffix) {
                    if let cartPeerID = cartID(fromStoredFileName: name) {
                        loaded.unreadableCarts.insert(cartPeerID)
                    } else {
                        loaded.hasUnreadableFileWithoutCart = true
                    }
                }
                continue
            }
            guard let data = try? Data(contentsOf: url), let record = try? decoder.decode(SentCommand.self, from: data) else {
                // Kept as evidence where it can be, and the cart is warned either way. When the rename fails the bytes
                // stay in the pending slot, which `save` will refuse to replace.
                try? quarantine(url)
                if let cartPeerID = cartID(fromStoredFileName: name) {
                    loaded.unreadableCarts.insert(cartPeerID)
                } else {
                    loaded.hasUnreadableFileWithoutCart = true
                }
                continue
            }
            // A settled record left behind by a kill between the answer and the delete is not an obligation.
            guard record.state != .settled else {
                try? FileManager.default.removeItem(at: url)
                continue
            }
            loaded.records[record.key] = record
        }
        pruneEvidence(in: directory)
        return loaded
    }

    /// Writes the record and lets the caller report a failure it must not send past.
    ///
    /// Never replaces a different command in the same cart and session: the id in that file is the only thing that can
    /// settle the change it describes, so a collision is refused rather than resolved. An unreadable file is quarantined
    /// first, and a quarantine that cannot be confirmed refuses the write instead of destroying the only evidence.
    static func save(_ record: SentCommand) throws {
        guard record.state != .settled, let url = fileURL(for: record.key) else { throw Failure.writeFailed }
        guard let directory else { throw Failure.storeUnavailable }
        if let stored = storedRecord(at: url) {
            guard stored.command.id == record.command.id else {
                throw Failure.recordHoldsAnotherCommand(commandID: stored.command.id)
            }
        } else if FileManager.default.fileExists(atPath: url.path) {
            // Unreadable: nothing can be settled from those bytes, so the slot is taken, but only once the evidence has
            // actually moved out of the way.
            try quarantine(url)
        }
        guard FileManager.default.fileExists(atPath: url.path) || openRecordCount() < maximumRecords else {
            throw Failure.tooManyRecords
        }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try JSONEncoder().encode(record).write(to: url, options: .atomic)
        } catch {
            throw Failure.writeFailed
        }
    }

    /// Deletes the record and confirms it is gone. A delete this cannot confirm throws, so the caller keeps the
    /// obligation instead of assuming the phone is clear.
    static func delete(_ key: SentCommand.Key) throws {
        guard directory != nil else { throw Failure.storeUnavailable }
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

    private static func storedRecord(at url: URL) -> SentCommand? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(SentCommand.self, from: data)
    }

    /// The cart and session a pending file name carries, so a file moved aside still says which slot it belonged to.
    private static func slotName(fromStoredFileName name: String) -> String? {
        guard name.hasPrefix(fileNamePrefix), name.hasSuffix(fileNameSuffix) else { return nil }
        let core = name.dropFirst(fileNamePrefix.count).dropLast(fileNameSuffix.count)
        guard core.count == 73,
              UUID(uuidString: String(core.prefix(36))) != nil,
              UUID(uuidString: String(core.suffix(36))) != nil else { return nil }
        return String(core)
    }

    /// Renames a file the phone cannot decode so the evidence outlives the next write for that slot, and confirms the
    /// original name is gone: writing over a file that is still there would destroy the evidence the rename exists for.
    private static func quarantine(_ url: URL) throws {
        let slot = slotName(fromStoredFileName: url.lastPathComponent) ?? "unknown"
        let name = "\(corruptFilePrefix)\(slot)-\(UUID().uuidString)\(fileNameSuffix)"
        do {
            try FileManager.default.moveItem(at: url, to: url.deletingLastPathComponent().appendingPathComponent(name))
        } catch {
            throw Failure.quarantineFailed
        }
        guard !FileManager.default.fileExists(atPath: url.path) else { throw Failure.quarantineFailed }
    }

    /// Bounds the evidence: a few quarantined files per cart, oldest removed. The newest file for a cart is never removed,
    /// so the cart keeps its warning for as long as any evidence survives. Evidence is bounded separately from
    /// `maximumRecords`, which counts pending files only.
    private static func pruneEvidence(in directory: URL) {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return }
        var filesByCart: [UUID: [(url: URL, created: Date)]] = [:]
        var unscoped: [(url: URL, created: Date)] = []
        for name in names where name.hasPrefix(corruptFilePrefix) && name.hasSuffix(fileNameSuffix) {
            let url = directory.appendingPathComponent(name)
            let created = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
            if let cartPeerID = cartID(fromStoredFileName: name) {
                filesByCart[cartPeerID, default: []].append((url, created))
            } else {
                unscoped.append((url, created))
            }
        }
        for files in filesByCart.values {
            for file in files.sorted(by: { $0.created > $1.created }).dropFirst(maximumEvidenceFilesPerCart) {
                try? FileManager.default.removeItem(at: file.url)
            }
        }
        for file in unscoped.sorted(by: { $0.created > $1.created }).dropFirst(maximumEvidenceFilesPerCart) {
            try? FileManager.default.removeItem(at: file.url)
        }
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
    /// This phone cannot read its own record of previously sent changes, so it will not send anything that could
    /// overwrite one.
    case commandStoreUnavailable
    /// This phone already holds a different unconfirmed change for this cart and session, so a fresh one would replace
    /// the only id that can settle it.
    case commandRecordConflict(commandID: UUID)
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
        case .commandStoreUnavailable: "This phone could not read its record of previously sent changes, so nothing was sent. Retry once phone storage is available, or verify the change on the iPad instead of repeating it."
        case .commandRecordConflict: "This phone has a different unconfirmed change for this cart. Retry that one."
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
