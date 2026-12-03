//
//  HomeScreen.swift
//  CH4-IOT-CART
//
//  Created by kiki on 07/07/26.
//

import SwiftUI
import SwiftData
import SharedLogic

private enum ScanPhase {
    case scanningBarcode
    case validatingItem
}

struct HomeScreen: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @EnvironmentObject private var connectionManager: CartServer
    @Query(sort: \GroceryItem.dateAdded, order: .reverse) private var cartItems: [GroceryItem]
    @Query private var catalogRows: [ProductDefinition]
    @State private var scanPhase: ScanPhase = .scanningBarcode
    @EnvironmentObject private var cartManager: CartManager
    @EnvironmentObject private var verification: VerificationCoordinator
    @StateObject private var productDetector = ProductDetector()
    @State private var scannedCode = ""
    @State private var scanMessage = "Scan the item barcode"
    @State private var didResetHomeSession = false
    
    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                ZStack{
                    //RECTANGLES
                        HStack(spacing: 0) {
                            
                            Rectangle()
                                .fill(.primaryGreen)
                                .frame(width: geometry.size.width * 0.4)
                            
                            Rectangle()
                                .fill(Color.tertiaryGrey)
                                .frame(width: geometry.size.width * 0.6)
                        }
                        .ignoresSafeArea()
                        
                        Image("WavePattern2")
                            .resizable()
                            .scaledToFill()
                            .opacity(0.05)
                            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                            .ignoresSafeArea()
                            .allowsHitTesting(false)
                    
                    HStack(spacing: 0) {
                       
                        VStack {
                            Text("easycart")
                                .font(.title2.weight(.bold))
                                .foregroundColor(.accent)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.leading, 40)
                                .padding(.top, 10)
                                .padding(.bottom, 20)
                            
                            Spacer()
                            
                            Text("Scan Items")
                                .font(.largeTitle.weight(.bold))
                                .padding(10)
                            
                            if !dynamicTypeSize.isAccessibilitySize {
                                Text("Hold the barcode inside the frame to scan items")
                                    .font(.body)
                                    .padding(.bottom, 20)
                            }
                            
                            if scanPhase == .scanningBarcode && !cartManager.isRemovingItem {
                                ScannerView(scannedCode: $scannedCode)
                                    .frame(height: 300)
                                    .cornerRadius(10)
                                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.blue, lineWidth: 2))
                                    .frame(maxWidth: 368, maxHeight: 368)
                                    .padding(.bottom, 20)
                            } else {
                                scannerPlaceholder
                                    .frame(height: 300)
                                    .frame(maxWidth: 368, maxHeight: 368)
                                    .padding(.bottom, 20)
                            }
                            
                            Text(scanMessage)
                                .font(.body)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 24)
                                .padding(.bottom, 20)
                            
                            if let unsavedRecords = verification.unsavedRecordsMessage {
                                // Persistent on purpose: it stays until the row is actually in the store, and it
                                // names what is missing rather than promising what did not happen.
                                Text(unsavedRecords)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Color.accent)
                                    .multilineTextAlignment(.center)
                                    .padding(.horizontal, 24)
                                    .padding(.bottom, 20)
                            }
                            
                            Spacer()
                            
                            HStack(spacing: 16) {
                                NavigationLink {
                                    MapView()
                                } label: {
                                    Image(systemName: "map.fill")
                                        .font(.title3.weight(.semibold))
                                        .foregroundStyle(Color.primaryGreen)
                                        .frame(width: 52, height: 52)
                                        .background(.white, in: Circle())
                                }
                                .buttonStyle(.plain)

                                NavigationLink {
                                    ShoppingListView()
                                } label: {
                                    Image(systemName: "checklist")
                                        .font(.title3.weight(.semibold))
                                        .foregroundStyle(Color.primaryGreen)
                                        .frame(width: 52, height: 52)
                                        .background(.white, in: Circle())
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.bottom, dynamicTypeSize.isAccessibilitySize ? 28 : 10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.leading, 40)
                        }
                        .foregroundStyle(.white)
//                        .background(.primaryGreen)
                        .frame(width: geometry.size.width * 0.4)
                        ZStack {
                            Rectangle()
                                .fill(Color.clear)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .ignoresSafeArea()
                            
                            if let review = verification.pendingReview {
                                // The decision replaces the cart list until the attempt is settled.
                                reviewPanel(for: review)
                            } else if cartItems.isEmpty {
                                emptyCartView
                            } else {
                                VStack(spacing: 0) {
                                    RecommendationsSection(recommendations: sampleRecommendations)
                                    CartListView(cartManager: cartManager)
                                }
                            }
                        }
                    }
                
                    }
                
                
              
//                .ignoresSafeArea()

                
            }
        }
       
        .onAppear {
            // The cart's writer and its phone wiring are attached with the session, before this screen exists.
            DataService.seedDatabase(context: modelContext)
            resetHomeSessionIfNeeded()
        }
        .onChange(of: scannedCode) { _, code in
            guard !code.isEmpty, scanPhase == .scanningBarcode, !cartManager.isRemovingItem else { return }
            processScannedBarcode(code)
        }
        .onChange(of: cartManager.cartErrorMessage) { _, message in
            guard let message else { return }

            // The cart refused or could not store the change: say why on the line the scanner already uses, and
            // put the scanner back so the item can be scanned again.
            scanPhase = .scanningBarcode
            scanMessage = message
            cartManager.cartErrorMessage = nil
        }
        .onChange(of: verification.statusMessage) { _, message in
            // The coordinator owns the wording for a scan in progress, including "not added yet" while an item
            // waits for review.
            guard scanPhase == .validatingItem else { return }
            scanMessage = message
        }
        .onChange(of: verification.lastSettlement) { _, settlement in
            // A settlement, not the outcome: two machine-supported scans of the same product carry equal outcomes
            // and only the identity of this event can tell them apart.
            guard let settlement else { return }

            switch settlement.outcome {
            case .machineSupported, .manuallyConfirmed, .cancelled:
                // Settled and off the screen: the barcode scanner comes back for the next item.
                productDetector.stopScanning()
                scannedCode = ""
                scanPhase = .scanningBarcode
                scanMessage = verification.statusMessage
            case .flagMismatch, .inconclusive:
                // Waiting for a human. The camera keeps running so Retry has something to retry.
                break
            }
        }
        .onChange(of: verification.pendingReview) { _, review in
            // The panel replaces the cart list, and with it the removal dialog and its state. Clearing the flag is
            // what keeps the scanner from coming back paused once the review is settled.
            guard review != nil else { return }
            cartManager.isRemovingItem = false
        }
    }
    
    /// Demo recommendations for the cart's current lines. Read-only: nothing here reaches the cart, storage or a
    /// snapshot, so the strip can never change what the cashier scanned.
    private var sampleRecommendations: [Recommendation] {
        guard let catalog else { return [] }
        return SampleRecommendationProvider().recommendations(for: cartManager.cartLines, catalog: catalog)
    }

    /// The seeded catalog, for naming a suggestion. A catalog that cannot be built (a duplicated barcode, a price
    /// that is not a rupiah amount) costs the strip rather than the cart screen.
    private var catalog: Catalog? {
        let products = catalogRows.compactMap { row -> CatalogProduct? in
            guard row.price.isFinite, row.price >= 0, row.price <= 1_000_000_000_000_000 else { return nil }
            return CatalogProduct(
                productID: ProductID(row.barcode),
                displayName: row.name,
                unitPrice: Money(amount: Int(row.price.rounded()))
            )
        }
        return try? Catalog(products: products)
    }

    private var scannerPlaceholder: some View {
        RoundedRectangle(cornerRadius: 10)
            .fill(Color.white.opacity(0.18))
            .overlay {
                VStack(spacing: 12) {
                    Image(systemName: scanPhase == .validatingItem ? "cart.badge.plus" : "barcode.viewfinder")
                        .font(.system(size: 48, weight: .semibold))
                    Text(scanPhase == .validatingItem ? "Waiting for item validation" : "Scanner paused")
                        .font(.body.weight(.medium))
                }
                .foregroundStyle(.white)
            }
    }
    
    private var emptyCartView: some View {
        VStack {
            VStack {
                Text("My Cart")
                    .font(.largeTitle.weight(.bold))
                    .foregroundStyle(Color.primaryGreen)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 40)
                
                Text("View your scanned items")
                    .font(.title3)
                    .foregroundStyle(Color.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 40)
            }
            
            Spacer()
            
            Image(systemName: "cart")
                .font(.system(size: 100))
                .foregroundStyle(Color.secondaryText)
                .padding(.bottom, 20)
            
            Text("Scan your first item to get started")
                .font(.title2)
                .foregroundStyle(Color.secondaryText)
            
            Spacer()
            
            ZStack {
                Rectangle()
                    .fill(Color.background)
                    .frame(maxWidth: .infinity, maxHeight: 128)
                    
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Total")
                            .font(.body.weight(.bold))
                            .foregroundColor(.text)
                        
                        Text("Rp-")
                            .font(.largeTitle.weight(.bold))
                            .foregroundColor(.primaryGreen)
                    }
                    .padding(.leading, 40)
                    
                    Spacer()
                    
                    NavigationLink {
                        PaymentView()
                    } label: {
                        Text("Finish Shopping")
                            .font(.body.weight(.semibold))
                            .foregroundColor(.white)
                            .padding(.vertical, 16)
                            .padding(.horizontal, 24)
                            .background(Color.primaryGreen)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 40)
                    .padding(.vertical, 24)
                }
            }
        }
        .ignoresSafeArea(edges: .bottom)
    }
    
    /// The review panel: a right-column takeover shown while an attempt needs a human decision. A review-required
    /// attempt has not touched the cart, so this panel is the only place the item can be added from.
    private func reviewPanel(for attempt: VerificationAttempt) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Needs review")
                .font(.caption.weight(.bold))
                .textCase(.uppercase)
                .foregroundStyle(Color.accent)
                .padding(.top, 24)
            
            Text(reviewClaim(for: attempt))
                .font(.title2.weight(.bold))
                .foregroundStyle(Color.text)
                .padding(.top, 6)
            
            if let name = productName(for: attempt.productID) {
                Text("Scanned: \(name)")
                    .font(.body)
                    .foregroundStyle(Color.text)
                    .padding(.top, 4)
            }
            
            Text(reviewEvidence(for: attempt))
                .font(.subheadline)
                .foregroundStyle(Color.gray)
                .padding(.top, 10)
            
            Button {
                restartRearCamera()
                verification.retryCamera()
            } label: {
                panelButtonLabel("Retry camera", foreground: .white, fill: Color.primaryGreen)
            }
            .buttonStyle(.plain)
            .padding(.top, 18)
            
            Button {
                verification.confirmManually()
            } label: {
                panelButtonLabel("Confirm manually", foreground: Color.accent)
                    .overlay(Capsule().stroke(Color.accent, lineWidth: 1.5))
            }
            .buttonStyle(.plain)
            .padding(.top, 10)
            
            HStack(spacing: 20) {
                Button("Rescan item") {
                    verification.cancel(reason: "rescanned the item")
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.text)
                
                Button("Cancel") {
                    verification.cancel(reason: "cancelled at review")
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.gray)
            }
            .font(.body.weight(.medium))
            .padding(.top, 14)
            
            Spacer()
            
            VStack(alignment: .leading, spacing: 6) {
                if let pricing = cartManager.pricing {
                    cartSummaryRow("Subtotal", formattedRupiah(pricing.subtotal))
                    
                    if pricing.discount.amount > 0 {
                        cartSummaryRow("Discount", "- \(formattedRupiah(pricing.discount))")
                    }
                    
                    HStack(alignment: .lastTextBaseline) {
                        Text("Total")
                            .font(.body.weight(.bold))
                            .foregroundStyle(Color.text)
                        
                        Spacer()
                        
                        Text(formattedRupiah(pricing.total))
                            .font(.title2.weight(.bold))
                            .foregroundStyle(Color.primaryGreen)
                    }
                    .padding(.top, 4)
                } else {
                    // A cart that could not be priced says so here rather than being totalled by this panel, which
                    // would disagree with the cart list about what the shopper owes.
                    Text("Total unavailable")
                        .font(.body.weight(.bold))
                        .foregroundStyle(Color.text)
                    
                    Text(cartManager.pricingFailure ?? "The cart could not be priced.")
                        .font(.caption)
                        .foregroundStyle(Color.gray)
                }
            }
            .padding(.vertical, 24)
        }
        .padding(.horizontal, 40)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .onAppear {
            // Panel appearance is one of the moments unsaved provenance gets another chance.
            verification.flushUnsavedOutcomes()
        }
    }
    
    private func panelButtonLabel(_ title: String, foreground: Color, fill: Color = .clear) -> some View {
        Text(title)
            .font(.body.weight(.semibold))
            .foregroundStyle(foreground)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(fill, in: Capsule())
    }
    
    /// The catalog name of the item under review, read from the scan that opened the attempt rather than from
    /// screen state, so the panel still names it when the screen is rebuilt (a reconnect, for example).
    private func productName(for productID: ProductID) -> String? {
        let barcode = productID.rawValue
        let descriptor = FetchDescriptor<ProductDefinition>(predicate: #Predicate { $0.barcode == barcode })
        return try? modelContext.fetch(descriptor).first?.name
    }
    
    /// What the machine read that needs a human. Timeouts and thin evidence share one wording because both mean
    /// the camera did not vouch for anything.
    private func reviewClaim(for attempt: VerificationAttempt) -> String {
        switch attempt.resolution {
        case .flagMismatch: "Camera saw a different item"
        case .inconclusive: "Camera saw nothing usable"
        case .machineSupported, .manuallyConfirmed, .cancelled, nil: "Item needs review"
        }
    }
    
    /// One line of the machine's own evidence: the labels it named, their best score, how often it saw them. Only
    /// observations the policy counts as confident are shown, so the line explains the decision it sits under.
    private func reviewEvidence(for attempt: VerificationAttempt) -> String {
        let counted = attempt.observations.filter { $0.confidence >= verification.policy.minimumConfidence }
        guard !counted.isEmpty else { return "no matching evidence" }
        
        let labels = Dictionary(grouping: counted, by: \.label)
            .compactMap { label, observations -> (label: String, best: Double, count: Int)? in
                guard let best = observations.map(\.confidence).max() else { return nil }
                return (label, best, observations.count)
            }
            .sorted { $0.best > $1.best }
            .prefix(2)
            .map { "\($0.label) \(String(format: "%.2f", $0.best))\($0.count > 1 ? " x\($0.count)" : "")" }
        
        return labels.joined(separator: ", ")
    }
    
    /// One line of the review panel's cart summary. Every figure is the cart's own pricing, so the panel cannot
    /// disagree with the cart list about what the shopper owes.
    private func cartSummaryRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value)
        }
        .font(.body)
        .foregroundStyle(Color.text)
    }
    
    private func formattedRupiah(_ amount: Money) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.groupingSeparator = "."
        formatter.decimalSeparator = ","
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 2
        return "Rp \(formatter.string(from: NSNumber(value: amount.amount)) ?? "0,00")"
    }
    
    private func resetHomeSessionIfNeeded() {
        guard !didResetHomeSession else { return }
        didResetHomeSession = true
        
        productDetector.stopScanning()
        cartManager.resetSession()
        scannedCode = ""
        scanPhase = .scanningBarcode
        scanMessage = "Scan the item barcode"
        
        resumeAttemptIfNeeded()
    }
    
    /// This screen can be rebuilt (a disconnect and reconnect, for example) while the coordinator still holds an
    /// attempt. Land back on the item instead of on the barcode scanner, with the camera running: otherwise the
    /// review is unreachable and Retry has no camera behind it.
    private func resumeAttemptIfNeeded() {
        guard verification.isAttemptActive else { return }
        scanPhase = .validatingItem
        scanMessage = verification.statusMessage
        restartRearCamera()
    }
    
    /// Wires the detector to the coordinator and asks it to run. The detector serialises configuration and the
    /// running state itself, so asking again is safe and cannot race a stop that was requested first.
    private func restartRearCamera() {
        productDetector.verificationCoordinator = verification
        productDetector.startScanning()
    }
    
    private func processScannedBarcode(_ barcode: String) {
        switch cartManager.registerScan(barcode: barcode) {
        case .success(let product):
            scanMessage = "Now place \(product.name) in the cart"
            scanPhase = .validatingItem

            restartRearCamera()
            verification.begin(productID: ProductID(product.barcode), expectedLabel: product.aiLabel)

        case .failure(.notFound(let barcode)):
            scanMessage = "Barcode not found: \(barcode)"

        case .failure(.cartNotReady):
            scanMessage = "Cart is not ready yet"

        case .failure(.readFailed(let error)):
            scanMessage = "Could not read the catalog: \(error.localizedDescription)"
        }
    }
}

#Preview {
    HomeScreen()
}
