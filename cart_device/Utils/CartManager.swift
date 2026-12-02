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

/// The app-facing cart: it turns a scan, a correction or a removal into one cart command and keeps the
/// verification bookkeeping the cameras need. It never mutates a cart row itself; `CartCommandService`
/// is the single writer.
class CartManager: ObservableObject {
    @Published var expectedItems: [String: Int] = [:]
    @Published var verifiedCart: [String: Int] = [:]
    
    @Published var products: [ProductDefinition] = []
    
    @Published var recommendations: [(name: String, aiLabel: String, confidence: Double)] = []
    
    @Published var verificationSuccess: Bool = false
    
    @Published var showTheftAlert: Bool = false
    @Published var alertMessage: String = ""
    @Published var isRemovingItem: Bool = false
    /// A cart write that failed, phrased for the scan screen. The screen shows it and clears it.
    @Published var cartErrorMessage: String?
    
    var modelContext: ModelContext?
    
    /// Where cart snapshots go after each persisted command. `ContentView` points this at the phone server when
    /// the session is attached; until then, and whenever no phone is connected, publishing is a no-op.
    weak var snapshotPublisher: (any CartSnapshotPublishing)? {
        didSet { commandService?.publisher = snapshotPublisher }
    }
    
    private let aprioriEngine = AprioriEngine()
    private var commandService: CartCommandService?

    /// The cart right now, for a phone that has just established. Nil when the cart cannot be read, which leaves
    /// the phone with no snapshot rather than an empty one.
    func currentSnapshot() -> CartSnapshot? {
        guard let service = cartService() else { return nil }
        return try? service.snapshot()
    }
    
    func resetSession() {
        expectedItems.removeAll()
        verifiedCart.removeAll()
        products.removeAll()
        recommendations.removeAll()
        verificationSuccess = false
        showTheftAlert = false
        alertMessage = ""
        isRemovingItem = false
        cartErrorMessage = nil
    }
    
    init() {
        trainWithMockData()
    }
    
    private func trainWithMockData() {
        let historicalTransactions = [
            ["apple", "milk"],
            ["apple", "milk", "bread"],
            ["milk", "bread"],
            ["apple", "bread"],
            ["apple", "milk"],
            ["milk", "bread", "apple"]
        ]
        
        aprioriEngine.train(transactions: historicalTransactions, minSupport: 0.3, minConfidence: 0.5)
    }
    
    // MARK: - Cart mutation
    
    /// The one way the cart changes: a single command into the cart's writer.
    @discardableResult
    func applyCartCommand(_ kind: CartCommandKind) -> CartMutationResult {
        guard let service = cartService() else { return .failed(.missingSession) }
        return service.apply(kind)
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
    
    //front cam
    func registerScan(barcode: String) -> VerifyItemResult {
        print("registerscan barcode: \(barcode)")
        guard let context = modelContext else {
            print("CARTMANAGER ERROR: modelContext is nil!")
            return .missingContext
        }
        
        let descriptor = FetchDescriptor<ProductDefinition>(predicate: #Predicate { $0.barcode == barcode })
        
        do {
            if let product = try context.fetch(descriptor).first {
                let aiLabel = product.aiLabel.lowercased()
                expectedItems[aiLabel, default: 0] += 1
                
                print("CARTMANAGER SUCCESS: Found '\(product.name)'. AI Label: '\(aiLabel)'.")
                return .matched(product)
            } else {
                print("CARTMANAGER WARNING: Barcode '\(barcode)' NOT FOUND in database.")
                return .notFound(barcode: barcode)
            }
        } catch {
            print("CARTMANAGER ERROR: fetching product: \(error)")
            return .failed(error)
        }
    }
    
    //rear cam
    func verifyItemInCart(detectedItemName: String) {
        guard let context = modelContext else { return }
        let aiLabel = detectedItemName.lowercased()
        
        guard let expectedCount = expectedItems[aiLabel], expectedCount > 0 else {
            DispatchQueue.main.async {
                print("ALERT: Unverified item '\(aiLabel)' entered the cart!")
                self.alertMessage = "Unverified item detected in cart: \(aiLabel)"
                self.showTheftAlert = true
            }
            return
        }
        
        let productDescriptor = FetchDescriptor<ProductDefinition>(predicate: #Predicate { $0.aiLabel == aiLabel })
        guard let product = try? context.fetch(productDescriptor).first else {
            print("CARTMANAGER WARNING: Verified AI label '\(aiLabel)' has no matching product definition.")
            return
        }
        
        // One unit of the scanned product, through the cart's writer. Nothing is claimed as verified until
        // the change is on disk, so a failed write leaves the item expected instead of silently missing.
        let result = applyCartCommand(.add(productID: ProductID(product.barcode), quantity: 1, source: .barcodeScan))
        guard result.isPersisted else {
            // Nothing was written, so the item stays expected and the screen is told why.
            print("CARTMANAGER ERROR: could not add verified item '\(product.name)' to the cart: \(result)")
            DispatchQueue.main.async { self.cartErrorMessage = result.failureMessage }
            return
        }
        
        DispatchQueue.main.async {
            self.expectedItems[aiLabel] = expectedCount - 1
            self.verifiedCart[aiLabel, default: 0] += 1
            
            print("Verified: '\(aiLabel)' entered the cart. Remaining expected: \(self.expectedItems[aiLabel]!)")
            
            if self.expectedItems[aiLabel] == 0 {
                self.expectedItems.removeValue(forKey: aiLabel)
            }
            
            self.verificationSuccess = true
            self.updateRecommendations()
        }
    }
    
    private func updateRecommendations() {
        guard let context = modelContext else {
            print(" [DEBUG] modelContext is nil in updateRecommendations")
            return
        }
        
        let currentLabels = Array(verifiedCart.keys)
        print("Asking Apriori for recommendations based on: \(currentLabels)")
        
        let suggestedLabels = aprioriEngine.getRecommendations(for: currentLabels)
        print("Apriori returned: \(suggestedLabels)")
        
        var finalRecommendations: [(name: String, aiLabel: String, confidence: Double)] = []
        
        for suggestion in suggestedLabels {
            let targetLabel = suggestion.item
            
            let descriptor = FetchDescriptor<ProductDefinition>(predicate: #Predicate { $0.aiLabel == targetLabel })
            
            if let product = try? context.fetch(descriptor).first {
                finalRecommendations.append((name: product.name, aiLabel: product.aiLabel, confidence: suggestion.confidence))
            }
        }
        
        DispatchQueue.main.async {
            self.recommendations = finalRecommendations
            print("UI Recommendations updated: \(finalRecommendations.count) items")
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
