import Foundation
import SwiftData

/// A recoverable cart session store error, suitable for display on the cart.
enum CartSessionStoreError: Error {
    case readFailed(Error)
    case multipleActiveSessions
    case saveFailed(Error)

    var message: String {
        switch self {
        case .readFailed: "Could not read the cart session."
        case .multipleActiveSessions: "Multiple active cart sessions were found."
        case .saveFailed: "Could not save the cart session."
        }
    }
}

/// Loads and saves cart sessions.
///
/// It shares the container's main context with `CartCommandService`, because the cart revision is written
/// there too: two contexts holding the same `CartSession` would let one overwrite the other's revision.
@MainActor
final class CartSessionRepository {
    private let context: ModelContext

    init(container: ModelContainer) {
        context = container.mainContext
    }

    func loadOrCreateActiveSession() throws -> CartSession {
        let descriptor = FetchDescriptor<CartSession>(predicate: #Predicate { $0.lifecycleState == "active" })
        let sessions: [CartSession]
        do {
            sessions = try context.fetch(descriptor)
        } catch {
            throw CartSessionStoreError.readFailed(error)
        }
        guard sessions.count <= 1 else { throw CartSessionStoreError.multipleActiveSessions }
        if let session = sessions.first { return session }
        let session = CartSession()
        context.insert(session)
        do {
            try context.save()
        } catch {
            context.delete(session)
            throw CartSessionStoreError.saveFailed(error)
        }
        return session
    }

    func update(_ session: CartSession, revision: Int64, lifecycleState: String, counterpartPeerID: UUID?) throws {
        session.revision = revision
        session.lifecycleState = lifecycleState
        session.counterpartPeerID = counterpartPeerID
        session.updatedAt = Date()
        do {
            try context.save()
        } catch {
            context.rollback()
            throw CartSessionStoreError.saveFailed(error)
        }
    }
}
