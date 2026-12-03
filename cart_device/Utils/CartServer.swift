//
//  CartServer.swift
//  cart_device
//

import SwiftUI
import Network
import Foundation
import Combine
import SwiftData
import SharedLogic

/// The cart's side of the pairing transport: Bonjour advertising, one handshake machine per
/// connection, and the durable session and credential writes that follow a human confirmation.
/// All work runs on the main queue.
final class CartServer: ObservableObject {
    /// True only once a phone finished the handshake, or while the cart runs in guest mode.
    @Published private(set) var isConnected = false
    /// The phone waiting for a human decision; the QR screen shows Confirm and Reject for it.
    @Published private(set) var pendingPeerID: UUID?
    @Published private(set) var isGuestMode = false
    /// True once a phone credential is stored, so the QR screen can offer Unpair.
    @Published private(set) var isPaired = false
    /// A persisted-state failure worth showing, because a half-paired cart is worse than a visible error.
    @Published private(set) var pairingError: String?

    var listener: NWListener?
    var modelContext: ModelContext?
    /// Where the cart's current state comes from when a phone establishes. `HomeScreen` points this at the cart.
    weak var snapshotSource: (any CartSnapshotSource)?
    /// Where a phone's commands are applied. `ContentView` points this at the cart's single writer; with nothing
    /// attached a command is answered as unavailable instead of being dropped.
    weak var commandHandler: (any CartCommandHandling)?

    /// The cart's stable identity. It doubles as the Bonjour name suffix, so the phone learns it from the QR.
    private let cartPeerID: UUID
    var cartID: String { cartPeerID.uuidString }

    private let credentialStore = PairingCredentialStore()
    private static let handshakeDeadline: TimeInterval = 15
    private var peerSessions: [UUID: PeerSession] = [:]
    private var session: CartSession?
    private var sessionRepository: CartSessionRepository?
    private var invitationStore: PairingInvitationStore?
    /// The invitation the current QR was rendered from; the one a connecting phone may prove against.
    private var liveInvitation: PairingInvitation?

    init() {
        if let savedID = UserDefaults.standard.string(forKey: "cart_device_id"), let peerID = UUID(uuidString: savedID) {
            self.cartPeerID = peerID
        } else {
            let peerID = UUID()
            UserDefaults.standard.set(peerID.uuidString, forKey: "cart_device_id")
            self.cartPeerID = peerID
        }

        startListener()
    }

    /// Called by ContentView once the durable session is loaded. Without a session the cart
    /// cannot issue invitations, so incoming connections are refused.
    func attach(session: CartSession, repository: CartSessionRepository) {
        self.session = session
        self.sessionRepository = repository
        invitationStore = PairingInvitationStore(sessionID: session.sessionID, boundPeerID: session.counterpartPeerID)
        publishState()
    }

    // MARK: - Invitations

    /// Issues a fresh 90s invitation for the QR. The QR screen calls this on appear.
    func makeInvitation() -> PairingInvitation? {
        let invitation = invitationStore?.issue(cartPeerID: cartPeerID)
        liveInvitation = invitation
        return invitation
    }

    /// Invalidates the current QR. The QR screen calls this on disappear.
    func revokeInvitation() {
        invitationStore?.revoke()
        liveInvitation = nil
        // A phone that connected for this QR is told why instead of waiting forever. Peers that
        // already proved themselves, and credential-only reconnects, are left alone.
        for peer in Array(peerSessions.values) where peer.isQRPeer {
            if case .established = peer.machine.state { continue }
            peer.machine.revoke()
            fail(peer, code: .unauthorized, message: "pairing code revoked")
        }
        publishState()
    }

    // MARK: - Listener

    func startListener() {
        listener?.cancel()

        let params = NWParameters.tcp
        params.includePeerToPeer = true

        let tcpOptions = NWProtocolTCP.Options()
        tcpOptions.enableKeepalive = true
        tcpOptions.keepaliveIdle = 2
        params.defaultProtocolStack.transportProtocol = tcpOptions

        let service = NWListener.Service(name: "Cart-\(cartID)", type: "_smartcart._tcp")
        listener = try? NWListener(using: params)
        listener?.service = service

        listener?.newConnectionHandler = { [weak self] connection in
            self?.setupConnection(connection)
        }

        listener?.start(queue: .main)
    }

    private func stopListener() {
        listener?.cancel()
        listener = nil
    }

    // MARK: - Connections

    private func setupConnection(_ connection: NWConnection) {
        guard let session else {
            // No durable session yet: refuse rather than pair against a session that does not exist.
            connection.cancel()
            return
        }
        let credential = credentialStore.load()
        let peer = PeerSession(connection: connection, machine: CartConnectionMachine(
            role: .cart,
            sessionID: session.sessionID,
            cartPeerID: cartPeerID,
            invitation: liveInvitation,
            credential: credential,
            revision: UInt64(max(session.revision, 0))
        ), isQRPeer: credential == nil && liveInvitation != nil)
        // Hold the peer from here on: the callbacks below capture it weakly, so without this the
        // attempt would be released before `.ready` and the challenge would never be sent.
        peerSessions[peer.id] = peer

        // A connection that never finishes the handshake must not be retained forever.
        let deadline = DispatchWorkItem { [weak self, weak peer] in
            guard let self, let peer, self.peerSessions[peer.id] === peer else { return }
            guard case .established = peer.machine.state else { return self.drop(peer) }
        }
        peer.deadline = deadline
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.handshakeDeadline, execute: deadline)

        connection.stateUpdateHandler = { [weak self, weak peer] state in
            DispatchQueue.main.async {
                guard let self, let peer, self.peerSessions[peer.id] === peer else { return }
                switch state {
                case .ready:
                    self.handleReady(peer)
                case .failed, .cancelled:
                    self.drop(peer)
                default:
                    break
                }
            }
        }
        connection.start(queue: .main)
    }

    /// The cart speaks first so the phone binds a challenge it did not choose.
    private func handleReady(_ peer: PeerSession) {
        peerSessions[peer.id] = peer
        let messages = peer.machine.send()
        for message in messages {
            if case .challenge(let challenge) = message { peer.challenge = challenge }
        }
        sendPlain(messages, to: peer)
        receiveLoop(peer)
        publishState()
    }

    private func receiveLoop(_ peer: PeerSession) {
        // Scoped to this exact attempt: a dropped connection's callback must not touch its replacement.
        guard peerSessions[peer.id] === peer else { return }
        peer.connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self, weak peer] data, _, isComplete, error in
            DispatchQueue.main.async {
                guard let self, let peer, self.peerSessions[peer.id] === peer else { return }
                if let data, !data.isEmpty { self.receive(data, from: peer) }
                guard self.peerSessions[peer.id] === peer else { return }
                if isComplete || error != nil {
                    self.drop(peer)
                } else {
                    self.receiveLoop(peer)
                }
            }
        }
    }

    /// Plaintext frames carry the handshake only; once the streams exist every frame is sealed.
    private func receive(_ data: Data, from peer: PeerSession) {
        if peer.cartToPhone != nil {
            receiveSealed(data, from: peer)
        } else {
            receivePlaintext(data, from: peer)
        }
    }

    private func receivePlaintext(_ data: Data, from peer: PeerSession) {
        let messages: [CartProtocolMessage]
        do {
            messages = try peer.messageDecoder.feed(data)
        } catch {
            fail(peer, code: .malformed, message: "unreadable handshake frame")
            return
        }
        for message in messages {
            // The machine keeps the salts private, so the connection record keeps the raw hello.
            // Capture the secret here too: the live invitation is cleared once pairing completes,
            // and the streams must derive from the secret this hello was actually verified against.
            if case .hello(let hello) = message {
                peer.hello = hello
                peer.secret = peer.secret ?? pairingSecret(for: hello)
            }
            do {
                // The ack is built inside `handle`, so the machine must hold the revision the cart is on now,
                // not the one it held when this phone connected.
                peer.machine.revision = durableRevision
                let responses = try peer.machine.handle(message)
                var establishedNow = false
                switch peer.machine.state {
                case .established(let peerID) where peer.phoneToCart == nil:
                    // A lost session write must not lock the bound phone out, and a binding that cannot
                    // be repaired must not be acked: refuse instead of reaching established.
                    guard reconcileBinding(for: peerID) else {
                        fail(peer, code: .internalError, message: "could not persist pairing")
                        return
                    }
                    clearHandshakeDeadline(peer)
                    deriveStreams(peer)
                    establishedNow = true
                case .awaitingCartConfirmation:
                    // A phone waiting on a human is not a stuck socket, so the deadline stops here too.
                    clearHandshakeDeadline(peer)
                default:
                    break
                }
                sendPlain(responses, to: peer)
                // The ack goes first: the phone switches to sealed decoding on it, so the cart follows sealed.
                if establishedNow { publishSnapshot(to: peer) }
            } catch let error as CartHandshakeError {
                fail(peer, code: error == .expired ? .expired : .unauthorized, message: "handshake rejected")
                return
            } catch {
                fail(peer, code: .malformed, message: "handshake rejected")
                return
            }
        }
        publishState()
    }

    private func receiveSealed(_ data: Data, from peer: PeerSession) {
        let frames: [Data]
        do {
            frames = try peer.sealedDecoder.feed(data)
        } catch {
            fail(peer, code: .malformed, message: "unreadable frame")
            return
        }
        for frame in frames {
            let plaintext: Data
            do {
                // Authenticated and replay-checked. Every frame the phone sends after the handshake holds exactly
                // one sealed message, and the cart is the only one that ever writes the cart.
                guard let opened = try peer.phoneToCart?.open(frame) else {
                    fail(peer, code: .unauthorized, message: "stream authentication failed")
                    return
                }
                plaintext = opened
            } catch {
                fail(peer, code: .unauthorized, message: "stream authentication failed")
                return
            }
            let messages: [CartProtocolMessage]
            do {
                messages = try peer.commandDecoder.feed(plaintext)
            } catch {
                fail(peer, code: .malformed, message: "unreadable command")
                return
            }
            for message in messages {
                // Commands are the only thing a phone says on this stream. Anything else asks for nothing: the cart
                // publishes snapshots unprompted, so an unexpected message is ignored rather than answered.
                guard case .command(let command) = message else { continue }
                answer(command, to: peer)
            }
        }
    }

    /// Applies one phone command through the cart's single writer and answers it on the sealed stream. A command that
    /// arrives before the writer is attached is answered as unavailable rather than dropped, so the phone learns that
    /// nothing happened instead of waiting for a result that will never come.
    private func answer(_ command: CartCommand, to peer: PeerSession) {
        let result = commandHandler?.applyPhoneCommand(command)
            ?? CartCommandResultMessage(commandID: command.id, outcome: .unavailable, snapshot: nil)
        sendSealed(.commandResult(result), to: peer)
    }

    /// Phone frames are keyed by the phone's salt, cart frames by the cart's: each direction has
    /// its own derived key. The machine has already checked both salts are 32 bytes.
    private func deriveStreams(_ peer: PeerSession) {
        guard peer.phoneToCart == nil, let hello = peer.hello, let challenge = peer.challenge,
              let secret = peer.secret else { return }
        peer.phoneToCart = try? CartAuthenticatedStream(invitationSecret: secret, connectionSalt: hello.phoneSalt, direction: .phoneToCart)
        peer.cartToPhone = try? CartAuthenticatedStream(invitationSecret: secret, connectionSalt: challenge.cartSalt, direction: .cartToPhone)
    }

    /// The secret the pending hello was signed with: the bound credential on a reconnect, else the live QR.
    private func pairingSecret(for hello: CartHello) -> Data? {
        if let credential = credentialStore.load(), credential.peerID == hello.peerID, hello.invitationID == PairingProof.reconnectInvitationID {
            return credential.secret
        }
        if let invitation = liveInvitation, invitation.invitationID == hello.invitationID {
            return invitation.secret
        }
        return nil
    }

    // MARK: - Pairing decisions

    /// Human approval. Persists the binding first and only then acks, so a phone is never told
    /// it is paired with a cart that failed to remember it.
    func confirmPairing() {
        guard let peer = pendingPeer() else { return }
        guard case .awaitingCartConfirmation(let peerID) = peer.machine.state,
              let hello = peer.hello,
              let challenge = peer.challenge,
              let secret = pairingSecret(for: hello),
              let repository = sessionRepository,
              let session else {
            fail(peer, code: .internalError, message: "could not persist pairing")
            return
        }
        do {
            // Burn the QR first: it must never pair a second phone, even if a later write fails.
            try invitationStore?.consume(hello, cartSalt: challenge.cartSalt)
            try credentialStore.save(PairingCredential(peerID: peerID, secret: secret))
        } catch {
            fail(peer, code: .internalError, message: "could not persist pairing")
            return
        }
        do {
            try repository.update(session, revision: session.revision, lifecycleState: session.lifecycleState, counterpartPeerID: peerID)
        } catch {
            // Without the session binding the credential must not survive either, or the next reconnect
            // would ack a phone the session does not name. The machine had no credential, so this only
            // removes the one this confirmation just wrote.
            do {
                try credentialStore.delete()
            } catch {
                pairingError = "Could not undo the pairing credential."
            }
            fail(peer, code: .internalError, message: "could not persist pairing")
            return
        }
        pairingError = nil
        liveInvitation = nil
        clearHandshakeDeadline(peer)
        deriveStreams(peer)
        // Same rule as a reconnect: the ack carries the revision the cart is on when the ack is sent.
        peer.machine.revision = durableRevision
        sendPlain(peer.machine.confirmPairing(), to: peer)
        publishSnapshot(to: peer)
        publishState()
    }

    /// Human refusal: tell the phone why, then drop it.
    func rejectPairing() {
        guard let peer = pendingPeer() else { return }
        fail(peer, code: .unauthorized, message: "pairing rejected")
    }

    /// Forgets the bound phone entirely: credential, session binding, live QR, and any connection.
    func unpair() {
        do {
            try credentialStore.delete()
        } catch {
            pairingError = "Could not remove the pairing credential."
        }
        if let repository = sessionRepository, let session {
            do {
                try repository.update(session, revision: session.revision, lifecycleState: session.lifecycleState, counterpartPeerID: nil)
            } catch {
                pairingError = "Could not clear the paired phone from the session."
            }
        }
        revokeInvitation()
        invitationStore = session.map { PairingInvitationStore(sessionID: $0.sessionID, boundPeerID: nil) }
        dropAll()
    }

    // MARK: - Sending

    /// Publishes the cart to every phone that finished the handshake: the snapshot is sealed with the cart's
    /// own stream and framed, so a phone learns about a change only over an authenticated, ordered channel.
    /// With no established peer this is a no-op, which is why callers never check whether one is connected.
    func sendSnapshot(_ snapshot: CartSnapshot) {
        for peer in peerSessions.values {
            sendSnapshot(snapshot, to: peer)
        }
    }

    /// Sends the cart's current state to one phone that has just established. A cart that cannot be read sends
    /// nothing, so the phone is never told about an empty cart the cart does not have.
    private func publishSnapshot(to peer: PeerSession) {
        guard let snapshot = snapshotSource?.currentSnapshot() else { return }
        sendSnapshot(snapshot, to: peer)
    }

    private func sendSnapshot(_ snapshot: CartSnapshot, to peer: PeerSession) {
        sendSealed(.snapshot(snapshot), to: peer)
    }

    /// Seals one message with the cart's own stream and frames it, so the phone reads it only over an authenticated,
    /// ordered channel. A failure leaves the stream untouched, so its counter has not moved and the next send is still
    /// ordered.
    private func sendSealed(_ message: CartProtocolMessage, to peer: PeerSession) {
        guard case .established = peer.machine.state, var stream = peer.cartToPhone else { return }
        guard let plaintext = try? CartMessageFraming.encode(message) else { return }
        guard let sealed = try? stream.seal(plaintext), let frame = try? CartSealedFraming.encode(sealed) else { return }
        // Write the advanced counter back: the stream is a value type and each send is one nonce.
        peer.cartToPhone = stream
        peer.connection.send(content: frame, completion: .contentProcessed { error in
            if let error { print("Cart sealed send failed: \(error)") }
        })
    }

    private func sendPlain(_ messages: [CartProtocolMessage], to peer: PeerSession) {
        for message in messages {
            guard let frame = try? CartMessageFraming.encode(message) else {
                drop(peer)
                return
            }
            peer.connection.send(content: frame, completion: .contentProcessed { error in
                if let error { print("Cart send failed: \(error)") }
            })
        }
    }

    /// Sends a final error and closes once it is written, so the phone sees the reason.
    /// Sealed once the streams exist: the phone stops parsing plaintext frames after the ack.
    private func fail(_ peer: PeerSession, code: CartRemoteError.Code, message: String) {
        let error = CartRemoteError(code: code, message: message)
        var frame = try? CartMessageFraming.encode(.error(error))
        if var stream = peer.cartToPhone, peer.phoneToCart != nil,
           let plaintext = frame,
           let sealed = try? stream.seal(plaintext),
           let sealedFrame = try? CartSealedFraming.encode(sealed) {
            peer.cartToPhone = stream
            frame = sealedFrame
        }
        if let frame {
            peer.connection.send(content: frame, completion: .contentProcessed { _ in peer.connection.cancel() })
        } else {
            peer.connection.cancel()
        }
        clearHandshakeDeadline(peer)
        peerSessions.removeValue(forKey: peer.id)
        publishState()
    }

    private func drop(_ peer: PeerSession) {
        peer.connection.cancel()
        clearHandshakeDeadline(peer)
        peerSessions.removeValue(forKey: peer.id)
        publishState()
    }

    private func dropAll() {
        for peer in peerSessions.values {
            peer.connection.cancel()
            clearHandshakeDeadline(peer)
        }
        peerSessions.removeAll()
        publishState()
    }

    /// The phone that is waiting for a decision, if any.
    private func pendingPeer() -> PeerSession? {
        peerSessions.values.first { if case .awaitingCartConfirmation = $0.machine.state { true } else { false } }
    }

    // MARK: - Binding

    /// A stored credential only counts for this binding when it names the peer that just proved
    /// itself, and the session must name that peer too. A missing session binding is repaired here;
    /// a binding to someone else, or a repair that cannot be written, is refused so no ack promises
    /// a session the cart does not have.
    private func reconcileBinding(for peerID: UUID) -> Bool {
        guard let repository = sessionRepository, let session,
              let credential = credentialStore.load(), credential.peerID == peerID else { return false }
        if session.counterpartPeerID == peerID { return true }
        guard session.counterpartPeerID == nil else { return false }
        do {
            try repository.update(session, revision: session.revision, lifecycleState: session.lifecycleState, counterpartPeerID: peerID)
            pairingError = nil
            return true
        } catch {
            pairingError = "Could not restore the paired phone on the session."
            return false
        }
    }

    /// Stops the handshake deadline once the peer is established or waiting on a human.
    private func clearHandshakeDeadline(_ peer: PeerSession) {
        peer.deadline?.cancel()
        peer.deadline = nil
    }

    /// The cart's durable revision right now. A connection outlives many cart changes, so every ack is built from
    /// this rather than from the revision the connection opened with.
    private var durableRevision: UInt64 {
        UInt64(max(session?.revision ?? 0, 0))
    }

    /// Publishes handshake state rather than socket state: the UI never claims a phone that has not proved itself.
    private func publishState() {
        var established = false
        var pending: UUID?
        for peer in peerSessions.values {
            switch peer.machine.state {
            case .established: established = true
            case .awaitingCartConfirmation(let peerID): pending = pending ?? peerID
            default: break
            }
        }
        isConnected = established || isGuestMode
        pendingPeerID = pending
        isPaired = credentialStore.load() != nil
    }

    // MARK: - Modes

    func enterGuestMode() {
        isGuestMode = true
        stopListener()
        publishState()
    }

    func disconnect() {
        dropAll()
        isGuestMode = false
        publishState()
        startListener()
    }
}

extension CartServer: CartSnapshotPublishing {}

/// One live connection: its handshake machine, its decoders, the salts, and the derived streams.
private final class PeerSession {
    let id = UUID()
    let connection: NWConnection
    var machine: CartConnectionMachine
    /// True when this connection may only pair through the QR that is on screen right now.
    let isQRPeer: Bool
    /// Cancels the connection if the handshake does not finish in time; cleared once it does.
    var deadline: DispatchWorkItem?
    var messageDecoder = CartMessageFrameDecoder()
    /// Splits the plaintext of the phone's sealed frames. Separate from `messageDecoder`, so a handshake fragment the
    /// phone abandoned can never be spliced onto a command.
    var commandDecoder = CartMessageFrameDecoder()
    var sealedDecoder = CartSealedFrameDecoder()
    var challenge: CartChallenge?
    var hello: CartHello?
    /// The secret the accepted hello was signed with, kept so stream derivation never re-resolves it.
    var secret: Data?
    /// Reads the phone's sealed frames, then the length-prefixed messages inside them: today that is commands only.
    var phoneToCart: CartAuthenticatedStream?
    var cartToPhone: CartAuthenticatedStream?

    init(connection: NWConnection, machine: CartConnectionMachine, isQRPeer: Bool) {
        self.connection = connection
        self.machine = machine
        self.isQRPeer = isQRPeer
    }
}
