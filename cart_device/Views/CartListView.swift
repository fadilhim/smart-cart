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
    
    private var originalTotal: Double {
        items.reduce(0) { total, item in
            total + item.price * Double(item.quantity)
        }
    }
    
    private var discountedTotal: Double {
        items.reduce(0) { total, item in
            total + finalPrice(for: item)
        }
    }
    
    private var savedPercentage: Int {
        guard originalTotal > 0 else { return 0 }
        return Int(((originalTotal - discountedTotal) / originalTotal * 100).rounded())
    }
    
    private func promoRequiredQuantity(for item: GroceryItem) -> Int? {
        if item.name == "OneMed Duckbill Mask" { return 2 }
        if item.name == "Indomie Goreng Ori" { return 5 }
        return nil
    }
    
    private func promoDiscountPercent(for item: GroceryItem) -> Int? {
        if item.name == "OneMed Duckbill Mask" { return 5 }
        if item.name == "Indomie Goreng Ori" { return 17 }
        return nil
    }
    
    private func isPromotionalItem(_ item: GroceryItem) -> Bool {
        promoRequiredQuantity(for: item) != nil && promoDiscountPercent(for: item) != nil
    }
    
    private func isDiscountApplied(for item: GroceryItem) -> Bool {
        guard let requiredQuantity = promoRequiredQuantity(for: item) else { return false }
        return item.quantity >= requiredQuantity
    }
    
    private func remainingQuantityForDiscount(for item: GroceryItem) -> Int {
        guard let requiredQuantity = promoRequiredQuantity(for: item) else { return 0 }
        return max(requiredQuantity - item.quantity, 0)
    }
    
    private func finalPrice(for item: GroceryItem) -> Double {
        let originalPrice = item.price * Double(item.quantity)
        guard isDiscountApplied(for: item), let discountPercent = promoDiscountPercent(for: item) else { return originalPrice }
        let multiplier = 1 - (Double(discountPercent) / 100)
        return (originalPrice * multiplier / 1000).rounded() * 1000
    }
    
    private func formattedRupiah(_ amount: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.groupingSeparator = "."
        formatter.decimalSeparator = ","
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 2
        
        let number = NSNumber(value: amount)
        return "Rp \(formatter.string(from: number) ?? "0,00")"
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
                            let isPromotional = isPromotionalItem(item)
                            let discountIsApplied = isDiscountApplied(for: item)
                            let shouldShowDiscountBanner = isPromotional && !discountIsApplied
                            let isSuggestedProduct = item.name == "La Fonte Spaghetti 100gr"
                            let hasPromotion = shouldShowDiscountBanner || isSuggestedProduct
                            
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
                                    
                                    // Formatted Price
                                    if discountIsApplied {
                                        VStack(alignment: .trailing, spacing: 4) {
                                            HStack(spacing: 6) {
                                                Text(formattedRupiah(item.price * Double(item.quantity)))
                                                    .font(.body)
                                                    .foregroundColor(.gray)
                                                    .strikethrough(true, color: .gray)
                                                
                                                Text("\(promoDiscountPercent(for: item) ?? 0)%")
                                                    .font(.caption.weight(.bold))
                                                    .foregroundColor(.accent)
                                                    .padding(.horizontal, 6)
                                                    .padding(.vertical, 3)
                                                    .background(Color.accent.opacity(0.18))
                                                    .clipShape(RoundedRectangle(cornerRadius: 6))
                                            }
                                            
                                            Text(formattedRupiah(finalPrice(for: item)))
                                                .font(.body.weight(.medium))
                                                .foregroundColor(.text)
                                        }
                                        .padding(.trailing, 12)
                                    } else {
                                        Text(formattedRupiah(item.price * Double(item.quantity)))
                                            .font(.body.weight(.medium))
                                            .foregroundColor(.text)
                                            .padding(.trailing, 12)
                                    }
                                }
                                .padding(.vertical, 8)
                                .padding(.horizontal, 0)
                                .background(
                                    RoundedRectangle(cornerRadius: hasPromotion ? 12 : 0)
                                        .fill(Color.white)
                                )
                                
                                if shouldShowDiscountBanner {
                                    Text("Buy \(remainingQuantityForDiscount(for: item)) more, get \(promoDiscountPercent(for: item) ?? 0)% off")
                                        .font(.body.weight(.bold))
                                        .foregroundColor(.white)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(.horizontal, 20)
                                        .padding(.top, 14)
                                        .padding(.bottom, 10)
                                        .background(Color.accent)
                                        .padding(.top, -6)
                                } else if isSuggestedProduct {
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
                            .background(hasPromotion ? Color.accent : Color.white)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .overlay {
                                if hasPromotion {
                                    RoundedRectangle(cornerRadius: 12)
                                        .stroke(Color.accent, lineWidth: 1.5)
                                }
                            }
                            
                            Divider()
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
                        
                        Text(formattedRupiah(discountedTotal))
                            .font(.largeTitle.weight(.bold))
                            .foregroundColor(.primaryGreen)
                        
                        if savedPercentage > 0 {
                            Text("Saved \(savedPercentage)%")
                                .font(.body)
                                .foregroundColor(.accent)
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


