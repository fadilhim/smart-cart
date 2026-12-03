//
//  CartListView.swift
//  CH4-IOT-CART
//
//  Created by kiki on 01/07/26.
//

import SwiftUI
import SwiftData
import SharedLogic

struct CartListView: View {
    @ObservedObject var cartManager: CartManager
    @Query(sort: \GroceryItem.dateAdded, order: .reverse) private var items: [GroceryItem]
    @State private var itemPendingRemoval: GroceryItem?
    @State private var removalScannedCode = ""
    @State private var removalMessage = "Please scan the item barcode to confirm removal"
    @State private var isRemovalComplete = false
    
    /// The cart's own price for one row, read from the cart's one calculation. Nil when the row is not in the
    /// pricing: the cart could not be priced, or the row left the cart after the calculation.
    private func pricedLine(for item: GroceryItem) -> PricedLine? {
        guard let barcode = item.barcode else { return nil }
        return cartManager.pricing?.lines.first { $0.productID.rawValue == barcode }
    }
    
    /// The share of the cart's subtotal its promotions took off, for the one line under the total.
    private var savedPercentage: Int {
        guard let pricing = cartManager.pricing, pricing.subtotal.amount > 0 else { return 0 }
        return Int((Double(pricing.discount.amount) / Double(pricing.subtotal.amount) * 100).rounded())
    }

    /// The one promotion hint the list shows, already worded: the cart's biggest saving, read from the pricing module
    /// rather than worked out here. Nil while the cart cannot be priced, when no line is short of a promotion, or when
    /// the hinted product has no row to name. A review panel replaces this list outright (`HomeScreen`), so there is
    /// nothing left to hide then.
    private var promoHintText: String? {
        guard cartManager.pricing != nil, let hint = cartManager.promoHints.first else { return nil }
        guard let item = items.first(where: { $0.barcode == hint.productID.rawValue }) else { return nil }
        return "Add \(hint.additionalUnitsRequired) more \(item.name) to save \(formattedRupiah(hint.projectedDiscount))"
    }
    
    /// The amounts one line carries: what it costs at catalog prices, what it earned off and what it costs. All
    /// three come from `CartPricing`, so the row never adds up or discounts a line itself.
    @ViewBuilder
    private func lineAmounts(for line: PricedLine) -> some View {
        if line.discount.amount > 0 {
            VStack(alignment: .trailing, spacing: 4) {
                HStack(spacing: 6) {
                    Text(formattedRupiah(line.subtotal))
                        .font(.body)
                        .foregroundColor(.gray)
                        .strikethrough(true, color: .gray)
                    
                    Text("- \(formattedRupiah(line.discount))")
                        .font(.caption.weight(.bold))
                        .foregroundColor(.accent)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Color.accent.opacity(0.18))
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                
                Text(formattedRupiah(line.total))
                    .font(.body.weight(.medium))
                    .foregroundColor(.text)
            }
        } else {
            Text(formattedRupiah(line.total))
                .font(.body.weight(.medium))
                .foregroundColor(.text)
        }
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
    
    var body: some View {
        ZStack {
            if items.isEmpty {
                VStack {
                    
                    Spacer()
                    
                    Image(systemName: "cart")
                        .font(.system(size: 100))
                        .foregroundStyle(Color.gray) // Ensure you have Color.secondaryText defined, or use .gray
                        .padding(.bottom, 20)
                    
                    Text("Scan your first item to get started")
                        .font(.title2)
                        .foregroundStyle(Color.gray)
                    
                    Spacer()
                    
                    ZStack{
                        Rectangle()
                            .fill(Color.background)
                            .frame(maxWidth: .infinity, maxHeight: 128)
                            
                        HStack{
                            
                            VStack(alignment: .leading, spacing: 04) {
                                Text("Total")
                                    .font(.body.weight(.bold))
                                    .foregroundColor(.text)
                                
                                Text("Rp-") // You will make this dynamic later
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
                                    .clipShape(Capsule()) // Makes the perfect pill shape
                            }
                            .buttonStyle(.plain)
                            .padding(.horizontal, 40)
                            .padding(.vertical, 24)

                        }
                        
                    }
                }
                //POKOKNYA INI YANG BIKIN GA KELIATAN
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.clear)
            }else{
                VStack(spacing: 0) {
                
                // 1. SCROLLABLE ITEMS AREA
                ScrollView {
                    VStack(spacing: 16) {
                        ForEach(items) { item in
                            let isSuggestedProduct = item.name == "La Fonte Spaghetti 100gr"
                            
                            VStack(spacing: 0) {
                                HStack {
                                    // Placeholder for your item image
                                    Rectangle()
                                        .fill(Color.gray.opacity(0.2))
                                        .frame(width: 99, height: 99)
                                        .cornerRadius(8)
                                        .padding(.leading, 12)
                                        .padding(.vertical, 12)
                                        .padding(.trailing, 12)
                                    
                                    VStack(alignment: .leading, spacing: 8) {
                                        Text(item.name)
                                            .font(.body)
                                            .foregroundColor(.text)
                                        
                                        // Custom minus/plus stepper
                                        HStack(spacing: 16) {
                                            Button(action: {
                                                itemPendingRemoval = item
                                                removalScannedCode = ""
                                                removalMessage = "Please scan the item barcode to confirm removal"
                                                isRemovalComplete = false
                                                cartManager.isRemovingItem = true
                                            }) {
                                                Image(systemName: "minus")
                                                    .font(.system(size: 16, weight: .bold))
                                                    .foregroundColor(.black)
                                            }
                                            
                                            Text("\(item.quantity)")
                                                .font(.body.weight(.bold))
                                            
                                            Button(action: { cartManager.increaseQuantity(of: item) }) {
                                                Image(systemName: "plus")
                                                    .font(.system(size: 16, weight: .bold))
                                                    .foregroundColor(.white) // White plus sign
                                                    .frame(width: 32, height: 32) // Forces the background into a square
                                                    .background(Color.accent) // Uses your orange accent color
                                                    .clipShape(Circle()) // Rounds the square into a perfect circle
                                            }
                                        }
                                        .padding(.leading, 16)
                                        .padding(.trailing, 4)
                                        .padding(.vertical, 4)
                                        .overlay(
                                            Capsule().stroke(Color.gray.opacity(0.5), lineWidth: 1)
                                        )
                                    }
                                    
                                    Spacer()
                                    
                                    // What the cart says this line costs. A row the pricing does not cover shows
                                    // no amount: the total it belongs to is missing too, and the bar under the list
                                    // says why.
                                    if let line = pricedLine(for: item) {
                                        lineAmounts(for: line)
                                            .padding(.trailing, 12)
                                    }
                                }
                                .padding(.vertical, 8)
                                .padding(.horizontal, 0)
                                .background(
                                    RoundedRectangle(cornerRadius: isSuggestedProduct ? 12 : 0)
                                        .fill(Color.white)
                                )
                                
                                if isSuggestedProduct {
                                    HStack(alignment: .center) {
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text("You Might Also Need")
                                                .font(.body)
                                                .foregroundColor(.white)
                                            
                                            Text("Parmesan Cheese Pasta")
                                                .font(.body.weight(.bold))
                                                .foregroundColor(.white)
                                        }
                                        
                                        Spacer()
                                        
                                        Button(action: { print("Find Product tapped") }) {
                                            Text("Find Product")
                                                .font(.body.weight(.bold))
                                                .foregroundColor(.accent)
                                                .padding(.horizontal, 18)
                                                .padding(.vertical, 10)
                                                .background(Color.white)
                                                .clipShape(Capsule())
                                        }
                                    }
                                    .padding(.horizontal, 20)
                                    .padding(.top, 14)
                                    .padding(.bottom, 14)
                                    .background(Color.accent)
                                    .padding(.top, -6)
                                }
                            }
                            .background(isSuggestedProduct ? Color.accent : Color.white)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .overlay {
                                if isSuggestedProduct {
                                    RoundedRectangle(cornerRadius: 12)
                                        .stroke(Color.accent, lineWidth: 1.5)
                                }
                            }
                            
                            Divider()
                        }

                        // At most one hint, as one plain line: the pricing module already ranked them.
                        if let promoHintText {
                            Text(promoHintText)
                                .font(.body)
                                .foregroundColor(.accent)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(24) // Internal padding inside the white card
                    .background(Color.white)
                    .cornerRadius(16)
                    .padding(.horizontal, 40) // External padding keeping it off the screen edges
                    .padding(.top, 20)
                }
                
                // 2. STICKY BOTTOM BAR
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Total")
                            .font(.body.weight(.bold))
                            .foregroundColor(.text)
                        
                        if let pricing = cartManager.pricing {
                            Text(formattedRupiah(pricing.total))
                                .font(.largeTitle.weight(.bold))
                                .foregroundColor(.primaryGreen)
                            
                            if savedPercentage > 0 {
                                Text("Saved \(savedPercentage)%")
                                    .font(.body)
                                    .foregroundColor(.accent)
                            }
                        } else {
                            // A cart that could not be priced says so where its total belongs, rather than showing a
                            // sum the cart itself never computed.
                            Text("Total unavailable")
                                .font(.title2.weight(.bold))
                                .foregroundColor(.secondaryText)
                            
                            if let failure = cartManager.pricingFailure {
                                Text(failure)
                                    .font(.caption)
                                    .foregroundColor(.gray)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    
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
                            .clipShape(Capsule()) // Makes the perfect pill shape
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 40)
                .padding(.vertical, 24)
                .background(Color.white)
                // This pushes the white background all the way through the iPad's bottom safe area
                .ignoresSafeArea(edges: .bottom)
                }
                // Ensure the background behind the scroll view matches the grey from your right-side ZStack
                .background(Color.tertiaryGrey)
            }
            
            
            if itemPendingRemoval != nil {
                Color.black.opacity(0.55)
                    .ignoresSafeArea()
                
                RemovalConfirmationPopup(
                    scannedCode: $removalScannedCode,
                    message: removalMessage,
                    isComplete: isRemovalComplete
                ) {
                    itemPendingRemoval = nil
                    removalScannedCode = ""
                    removalMessage = "Please scan the item barcode to confirm removal"
                    isRemovalComplete = false
                    cartManager.isRemovingItem = false
                }
                .padding(.horizontal, 70)
            }
        }
        .onChange(of: removalScannedCode) { _, code in
            guard !code.isEmpty, !isRemovalComplete else { return }
            processRemovalScan(code)
        }
    }
    
    private func processRemovalScan(_ barcode: String) {
        guard let item = itemPendingRemoval else { return }

        let result = cartManager.removeScannedItem(barcode: barcode, expectedItem: item)
        switch result {
        case .matched(let product):
            print("Removed \(product.name) from cart")
            removalScannedCode = ""
            removalMessage = "\(product.name) removed from cart"
            isRemovalComplete = true
            
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                itemPendingRemoval = nil
                removalScannedCode = ""
                removalMessage = "Please scan the item barcode to confirm removal"
                isRemovalComplete = false
            }
            
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                cartManager.isRemovingItem = false
            }

        case .notFound:
            removalMessage = "Barcode not found. Scan the product barcode again."
            removalScannedCode = ""

        case .notInCart(let product):
            removalMessage = "Scanned \(product.name), but selected item is \(item.name)."
            removalScannedCode = ""

        case .missingContext:
            removalMessage = "Cart is not ready yet. Try again."
            removalScannedCode = ""

        case .failed(let error):
            removalMessage = "Failed to remove item: \(error.localizedDescription)"
            removalScannedCode = ""
        }
    }
    
}

private struct RemovalConfirmationPopup: View {
    @Binding var scannedCode: String
    let message: String
    let isComplete: Bool
    let onCancel: () -> Void
    
    var body: some View {
        VStack(spacing: 22) {
            Text("You're about to remove an item from your cart.\nAre you sure you want to continue?")
                .font(.title.weight(.bold))
                .foregroundColor(.primaryGreen)
                .multilineTextAlignment(.center)
                .padding(.top, 12)
            
            if isComplete {
                removalPlaceholder
                    .aspectRatio(1, contentMode: .fit)
                    .frame(maxWidth: 560)
            } else {
                ScannerView(scannedCode: $scannedCode)
                    .aspectRatio(1, contentMode: .fit)
                    .frame(maxWidth: 560)
                    .background(Color.black)
                    .clipShape(RoundedRectangle(cornerRadius: 28))
            }
            
            Text(message)
                .font(.title3)
                .foregroundColor(.text)
                .multilineTextAlignment(.center)
            
            HStack(spacing: 18) {
                Rectangle()
                    .fill(Color.gray.opacity(0.35))
                    .frame(height: 1)
                
                Text("or")
                    .font(.title3)
                    .foregroundColor(.gray.opacity(0.7))
                
                Rectangle()
                    .fill(Color.gray.opacity(0.35))
                    .frame(height: 1)
            }
            
            Button(action: onCancel) {
                Text(isComplete ? "Done" : "Cancel")
                    .font(.title3.weight(.semibold))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 18)
                    .background(Color.primaryGreen)
                    .clipShape(Capsule())
            }
        }
        .padding(44)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 24))
    }
    
    private var removalPlaceholder: some View {
        RoundedRectangle(cornerRadius: 28)
            .fill(Color.gray.opacity(0.16))
            .overlay {
                VStack(spacing: 14) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 64, weight: .semibold))
                        .foregroundStyle(Color.primaryGreen)
                    Text("Scanner paused")
                        .font(.title3.weight(.medium))
                        .foregroundStyle(Color.text)
                }
            }
    }
}

#Preview {
    // TEMP DATABASE FOR CANVAS. The cart is filled through the cart's writer, so the canvas shows the real
    // projection and its stepper changes the cart the same way the app does.
    let config = ModelConfiguration(isStoredInMemoryOnly: true)
    let container = try! ModelContainer(
        for: GroceryItem.self,
        ProductDefinition.self,
        CartSession.self,
        PersistedCartLine.self,
        PersistedCommandReceipt.self,
        configurations: config
    )
    let context = container.mainContext

    let products = [
        ProductDefinition(barcode: "8991002101018", name: "Indomilk UHT Full Cream 850ml", aiLabel: "indomilk", price: 20_000),
        ProductDefinition(barcode: "8994887017676", name: "OneMed Duckbill Mask", aiLabel: "onemedduckbillmask", price: 54_300),
        ProductDefinition(barcode: "8991002101025", name: "La Fonte Spaghetti 100gr", aiLabel: "lafonte", price: 20_000),
    ]
    for product in products { context.insert(product) }
    context.insert(CartSession())
    try! context.save()

    let cartManager = CartManager()
    cartManager.modelContext = context
    _ = cartManager.applyCartCommand(.add(productID: ProductID(products[0].barcode), quantity: 1, source: .barcodeScan))
    _ = cartManager.applyCartCommand(.add(productID: ProductID(products[1].barcode), quantity: 2, source: .barcodeScan))
    _ = cartManager.applyCartCommand(.add(productID: ProductID(products[2].barcode), quantity: 1, source: .barcodeScan))

    return CartListView(cartManager: cartManager)
        .modelContainer(container)
}


