//
//  CartManager.swift
//  CH4-IOT-CART
//
//  Created by kiki on 02/07/26.
//

import SwiftUI
import SwiftData
import Combine
import SharedLogic

enum VerifyItemResult {
    case matched(ProductDefinition)
    case notFound(barcode: String)
    case notInCart(ProductDefinition)
    case missingContext
    case failed(Error)
}

/// Why a scanned barcode could not become a product: a lookup can fail without anything being wrong with the
/// cart.
enum ScanLookupError: Error {
    /// No product in the catalog carries this barcode.
    case notFound(barcode: String)
    /// The cart has no context yet, so the catalog cannot be read.
    case cartNotReady
    /// The catalog could not be read.
    case readFailed(Error)
}

/// The app-facing cart: it turns a cart command into one call into the cart's writer and never mutates a cart row
/// itself; `CartCommandService` is the single writer. Camera verification lives in `VerificationCoordinator`,
/// which is the only caller allowed to add an item on camera evidence.
class CartManager: ObservableObject {
    @Published var products: [ProductDefinition] = []

    /// The cart's lines as the writer last reported them, in first-added order. Screens derive content that
    /// depends on the cart's contents from here instead of reading storage themselves.
    @Published private(set) var cartLines: [CartLine] = []
    /// The revision those lines belong to. It moves only when the writer applied a command, so content derived
    /// from `cartLines` refreshes exactly when the cart does.
    @Published private(set) var cartRevision: UInt64 = 0
    /// What the cart costs, priced once by the cart's writer from the catalog and the promotions the catalog
    /// declares. Screens read their lines and totals from here instead of summing or applying a promotion rule
    /// themselves; nil means the cart could not be priced, and `pricingFailure` says why.
    @Published private(set) var pricing: CartPricing?
    /// Promotions the cart is one step short of, computed by the pricing module and refreshed with `pricing`, largest
    /// saving first. A screen shows one row from here and never works a threshold out itself. Empty whenever the cart
    /// could not be priced, since a hint rests on the same projection.
    @Published private(set) var promoHints: [PromoHint] = []
    /// Why `pricing` is nil for a cart that holds lines. Shown where a total would go, so a cart that cannot be
    /// priced is never mistaken for one that costs nothing.
    @Published private(set) var pricingFailure: String?
    
    @Published var isRemovingItem: Bool = false
    /// A cart write that failed, phrased for the scan screen. The screen shows it and clears it.
    @Published var cartErrorMessage: String?
    
    var modelContext: ModelContext?
    
    /// Where cart snapshots go after each persisted command. `ContentView` points this at the phone server when
    /// the session is attached; until then, and whenever no phone is connected, publishing is a no-op.
    weak var snapshotPublisher: (any CartSnapshotPublishing)? {
        didSet { commandService?.publisher = snapshotPublisher }
    }
    
    private var commandService: CartCommandService?

    /// The cart right now, for a phone that has just established. Nil when the cart cannot be read, which leaves
    /// the phone with no snapshot rather than an empty one.
    func currentSnapshot() -> CartSnapshot? {
        guard let service = cartService() else { return nil }
        return try? service.snapshot()
    }
    
    func resetSession() {
        products.removeAll()
        isRemovingItem = false
        cartErrorMessage = nil
        // A relaunch starts with no command behind it, so the lines and their totals come from the cart itself. A
        // cart that cannot be read leaves them empty, which only costs the sample recommendations.
        if let service = cartService(), let outcome = try? service.snapshotOutcome() {
            record(outcome)
        }
    }
    
    // MARK: - Cart mutation
    
    /// The one way the cart changes: a single command into the cart's writer.
    @discardableResult
    func applyCartCommand(_ kind: CartCommandKind) -> CartMutationResult {
        guard let service = cartService() else { return .failed(.missingSession) }
        let result = service.apply(kind)
        // Every answer carries the cart the writer now holds, refusals and retries included, so the lines follow
        // the cart even when the command itself changed nothing. The totals are derived from that same cart, so the
        // screens never read lines and prices from different revisions.
        if case .answered(let answer) = result {
            switch answer {
            case let .applied(cart, _), let .duplicate(cart, _), let .rejected(_, cart):
                record(service.snapshotOutcome(for: cart))
            }
        }
        return result
    }

    private func record(_ outcome: CartCommandService.SnapshotOutcome) {
        let snapshot = outcome.snapshot
        cartRevision = snapshot.revision
        cartLines = snapshot.cart.map { CartLine(productID: ProductID($0.productID), quantity: $0.quantity) }
        pricing = snapshot.pricing
        promoHints = outcome.promoHints
        // A snapshot of a cart that holds lines but carries no pricing cannot be totalled, and saying so beats
        // showing nothing where the total belongs.
        pricingFailure = outcome.pricingFailure
            ?? (snapshot.pricing == nil && !snapshot.cart.isEmpty
                ? "The cart could not be priced, so the total is unavailable."
                : nil)
    }
    
    /// The cart view's plus button: one more unit of an item the cart already holds.
    func increaseQuantity(of item: GroceryItem) {
        guard let barcode = item.barcode else {
            print("CARTMANAGER WARNING: cart row '\(item.name)' has no barcode, so it cannot be changed.")
            return
        }
        applyCartCommand(.add(productID: ProductID(barcode), quantity: 1, source: .manualCorrection))
    }
    
    /// The cart's writer, created once the view supplies a context. The service refuses to exist without an
    /// active session, so a cart that is not ready yet retries on the next command.
    func cartService() -> CartCommandService? {
        guard let modelContext else { return nil }
        if let commandService { return commandService }
        guard let service = CartCommandService(context: modelContext) else { return nil }
        service.publisher = snapshotPublisher
        commandService = service
        return service
    }
    
    // MARK: - Lookup
    
    /// Turns a scanned barcode into the catalog product it names. Nothing else changes here: whether the product
    /// may enter the cart is decided by `VerificationCoordinator` from camera evidence.
    func registerScan(barcode: String) -> Result<ProductDefinition, ScanLookupError> {
        guard let modelContext else {
            print("CARTMANAGER ERROR: modelContext is nil!")
            return .failure(.cartNotReady)
        }
        
        let descriptor = FetchDescriptor<ProductDefinition>(predicate: #Predicate { $0.barcode == barcode })
        
        do {
            guard let product = try modelContext.fetch(descriptor).first else {
                print("CARTMANAGER WARNING: barcode '\(barcode)' is not in the catalog.")
                return .failure(.notFound(barcode: barcode))
            }
            print("CARTMANAGER SUCCESS: found '\(product.name)' for barcode '\(barcode)'.")
            return .success(product)
        } catch {
            print("CARTMANAGER ERROR: fetching product: \(error)")
            return .failure(.readFailed(error))
        }
    }
    
    /// Removes one unit of the scanned product as a manual correction. The scanned product must be the item
    /// the cashier asked to remove: matched by barcode, or by name for a row written before barcodes.
    func removeScannedItem(barcode: String, expectedItem: GroceryItem) -> VerifyItemResult {
        guard let context = modelContext else {
            return .missingContext
        }

        let productDescriptor = FetchDescriptor<ProductDefinition>(
            predicate: #Predicate { $0.barcode == barcode }
        )
        
        let scannedProduct: ProductDefinition
        do {
            guard let found = try context.fetch(productDescriptor).first else {
                return .notFound(barcode: barcode)
            }
            scannedProduct = found
        } catch {
            print("CARTMANAGER ERROR: Failed to read the scanned product: \(error)")
            return .failed(error)
        }

        let isSameItem = expectedItem.barcode.map { $0 == scannedProduct.barcode } ?? (expectedItem.name == scannedProduct.name)
        guard isSameItem else {
            return .notInCart(scannedProduct)
        }

        let result = applyCartCommand(.remove(
            productID: ProductID(scannedProduct.barcode),
            quantity: 1,
            source: .manualCorrection
        ))
        
        switch result {
        case .answered(.applied(_, _)), .answered(.duplicate(_, _)):
            print("CARTMANAGER SUCCESS: Removed verified item '\(scannedProduct.name)' from the cart.")
            return .matched(scannedProduct)
        case let .answered(.rejected(rejection, _)):
            switch rejection {
            case .wouldGoNegative, .unknownProduct:
                return .notInCart(scannedProduct)
            default:
                print("CARTMANAGER ERROR: cart refused the removal of '\(scannedProduct.name)': \(rejection)")
                return .failed(rejection)
            }
        case let .failed(error):
            print("CARTMANAGER ERROR: Failed to remove scanned item: \(error)")
            return .failed(error)
        }
    }
}

extension CartManager: CartSnapshotSource {}

/// The phone's way into the cart: one command in, one answer out, and never a cart the cart cannot vouch for.
extension CartManager: CartCommandHandling {
    func applyPhoneCommand(_ command: CartCommand) -> CartCommandResultMessage {
        guard let service = cartService() else {
            return CartCommandResultMessage(commandID: command.id, outcome: .unavailable, snapshot: nil)
        }
        let message = service.applyPhoneCommand(command)
        // A phone command changes the same cart the cart screen shows, so its lines, totals and hints move with it.
        // The message carries the snapshot the phone sees; the hints stay off the wire, so the outcome is read back.
        if message.snapshot != nil, let outcome = try? service.snapshotOutcome() {
            record(outcome)
        }
        return message
    }
}
