//
//  PaymentView.swift
//  cart_device
//
//  Created by Fadil Himawan on 08/07/26.
//

import SwiftUI
import SwiftData
import SharedLogic

struct PaymentView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var cartManager: CartManager
    @Query(sort: \GroceryItem.dateAdded, order: .reverse) private var cartItems: [GroceryItem]

    /// Sample rows fill an empty screen, but they are not a cart: nothing priced them and no promotion applies to
    /// them. The screen says so rather than dressing them up as a basket.
    private var isSamplePreview: Bool {
        cartItems.isEmpty
    }

    private var items: [PaymentItem] {
        cartItems.isEmpty ? PaymentItem.sampleItems : cartItems.map { PaymentItem(item: $0) }
    }

    /// The cart's one calculation, computed by the cart and carried in its snapshot. Nil for the sample preview, and
    /// nil for a real cart that could not be priced.
    private var pricing: CartPricing? {
        isSamplePreview ? nil : cartManager.pricing
    }

    /// The three figures the summary shows. A real cart that could not be priced has none and says why; the sample
    /// preview has no cart, so its rows are summed at the prices they were written with.
    private var amounts: PaymentAmounts? {
        if let pricing {
            return PaymentAmounts(subtotal: pricing.subtotal, discount: pricing.discount, total: pricing.total)
        }
        guard isSamplePreview else { return nil }
        let subtotal = Money(amount: items.compactMap(\.listedSubtotal).reduce(0) { $0 + $1.amount })
        return PaymentAmounts(subtotal: subtotal, discount: .zero, total: subtotal)
    }

    private var totalItems: Int {
        items.reduce(0) { $0 + $1.quantity }
    }

    /// The cart's priced line for one row. Nil for a sample row, and for every row of a cart that could not be priced.
    private func pricedLine(for item: PaymentItem) -> PricedLine? {
        guard let barcode = item.barcode else { return nil }
        return pricing?.lines.first { $0.productID.rawValue == barcode }
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .topLeading) {
                Color.tertiaryGrey

                Image(.wavePattern2)
                    .resizable()
                    .scaledToFill()
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .clipped()
                    .opacity(0.045)

                VStack(alignment: .leading, spacing: 28) {
                    header

                    HStack(alignment: .top, spacing: 28) {
                        itemListCard
                            .frame(width: (proxy.size.width - 124) * 0.6)

                        OrderSummaryCard(
                            title: isSamplePreview ? "Sample cart preview" : "Order Summary Cart #67",
                            totalItems: totalItems,
                            amounts: amounts,
                            unavailableReason: isSamplePreview ? nil : cartManager.pricingFailure
                        )
                        .frame(maxWidth: .infinity)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 48)
                    .padding(.bottom, 32)
                }
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .ignoresSafeArea()
        .navigationBarBackButtonHidden(true)
    }

    private var header: some View {
        HStack(spacing: 18) {
            Button(action: { dismiss() }) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(Color.text)
                    .frame(width: 58, height: 58)
                    .background(.white.opacity(0.45), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Back")

            Text(isSamplePreview ? "Sample cart preview" : "Review Your Cart")
                .font(.system(size: 26, weight: .bold))
                .foregroundStyle(Color.text)
        }
        .padding(.top, 50)
        .padding(.horizontal, 48)
    }

    private var itemListCard: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(items) { item in
                    PaymentItemRow(item: item, line: pricedLine(for: item))

                    if item.id != items.last?.id {
                        Divider()
                            .background(Color.black.opacity(0.18))
                            .padding(.horizontal, 20)
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 18)
        }
        .scrollIndicators(.hidden)
        .background(.white.opacity(0.36), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .frame(maxHeight: .infinity)
    }
}

private struct PaymentItemRow: View {
    let item: PaymentItem
    /// What the cart says this row costs. Nil for a sample row, which no cart priced.
    let line: PricedLine?

    var body: some View {
        HStack(alignment: .center, spacing: 28) {
            ProductThumbnail(style: item.thumbnailStyle, title: item.shortName)
                .frame(width: 86, height: 86)

            VStack(alignment: .leading, spacing: 12) {
                Text(item.name)
                    .font(.system(size: 21, weight: .regular))
                    .foregroundStyle(Color.text)
                    .lineLimit(2)

                Text("x\(item.quantity)")
                    .font(.system(size: 20, weight: .regular))
                    .foregroundStyle(Color.text)
            }

            Spacer(minLength: 18)

            VStack(alignment: .trailing, spacing: 6) {
                if let line, line.discount.amount > 0 {
                    HStack(spacing: 6) {
                        Text(rupiahWithDecimals(line.subtotal))
                            .font(.system(size: 16))
                            .foregroundStyle(.gray)
                            .strikethrough(true, color: .gray)

                        Text("- \(rupiahWithDecimals(line.discount))")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Color.accent)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(Color.accent.opacity(0.18), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    }
                }

                rowAmount
            }
        }
        .padding(.vertical, 26)
    }

    /// What this row costs: the cart's own priced total, or a sample row's listed price, or nothing at all when the
    /// cart could not price it. A real row never falls back to a figure this screen made up, so it cannot contradict
    /// the summary above it.
    @ViewBuilder
    private var rowAmount: some View {
        if let amount = line?.total ?? item.listedSubtotal {
            Text(rupiahWithDecimals(amount))
                .font(.system(size: 21, weight: .regular))
                .foregroundStyle(Color.text)
        } else {
            Text("Unavailable")
                .font(.system(size: 21, weight: .regular))
                .foregroundStyle(Color.text)
        }
    }
}

private struct ProductThumbnail: View {
    let style: ProductThumbnailStyle
    let title: String

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(style.background)
                .shadow(color: .black.opacity(0.12), radius: 3, y: 2)

            VStack(spacing: 4) {
                Rectangle()
                    .fill(style.accent)
                    .frame(height: 12)

                Image(systemName: style.symbol)
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(style.accent)

                Text(title.uppercased())
                    .font(.system(size: 9, weight: .bold))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Color.text)
                    .minimumScaleFactor(0.6)
                    .lineLimit(2)
            }
            .padding(6)
        }
        .accessibilityHidden(true)
    }
}

private struct OrderSummaryCard: View {
    let title: String
    let totalItems: Int
    /// The cart's figures, or nil when there are none to show.
    let amounts: PaymentAmounts?
    /// Why there are no figures, for a real cart that could not be priced.
    let unavailableReason: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text(title)
                .font(.system(size: 25, weight: .bold))
                .foregroundStyle(Color.text)

            if let amounts {
                VStack(spacing: 16) {
                    summaryRow("Total Items", value: "\(totalItems)")
                    summaryRow("Subtotal", value: rupiah(amounts.subtotal))
                    summaryRow("Discounts", value: "- \(rupiah(amounts.discount))")
                }

                Divider()
                    .background(Color.black.opacity(0.22))

                HStack(alignment: .firstTextBaseline) {
                    Text("Total")
                        .font(.system(size: 28, weight: .bold))
                        .foregroundStyle(Color.text)

                    Spacer()

                    Text(rupiah(amounts.total))
                        .font(.system(size: 29, weight: .bold))
                        .foregroundStyle(Color.primaryGreen)
                }
                .padding(.top, 2)
            } else {
                // No figures rather than a sum this screen made up: the cart could not price itself, and the reason
                // is the cart's own.
                VStack(alignment: .leading, spacing: 8) {
                    summaryRow("Total Items", value: "\(totalItems)")
                    Text("Total unavailable")
                        .font(.system(size: 24, weight: .bold))
                        .foregroundStyle(Color.text)
                    Text(unavailableReason ?? "The cart could not be priced.")
                        .font(.system(size: 17, weight: .regular))
                        .foregroundStyle(Color.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            NavigationLink {
                CashierAssignmentView()
            } label: {
                Text("Proceed to Cashier")
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 18)
                    .background(Color.primaryGreen, in: Capsule())
                    .shadow(color: Color.primaryGreen.opacity(0.28), radius: 8, y: 4)
            }
            .buttonStyle(.plain)
            .padding(.top, 20)
        }
        .padding(20)
        .background(.white.opacity(0.36), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private func summaryRow(_ title: String, value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value)
        }
        .font(.system(size: 21, weight: .regular))
        .foregroundStyle(Color.text)
    }
}

private struct PaymentItem: Identifiable {
    let id: String
    /// The cart row this item shows. Nil for a sample row, which is in no cart.
    let barcode: String?
    let name: String
    let shortName: String
    let quantity: Int
    /// The price this row was written with. Set only for sample rows: a real row's amounts come from the cart's
    /// pricing, and its stored price column is a `Double` this screen must not turn into money.
    let listedUnitPrice: Money?
    let thumbnailStyle: ProductThumbnailStyle

    init(item: GroceryItem) {
        id = item.id.uuidString
        barcode = item.barcode
        name = item.name
        shortName = Self.shortName(for: item.name)
        quantity = item.quantity
        listedUnitPrice = nil
        thumbnailStyle = Self.thumbnailStyle(for: item.name)
    }

    init(id: String = UUID().uuidString, name: String, shortName: String, quantity: Int, listedUnitPrice: Money, thumbnailStyle: ProductThumbnailStyle) {
        self.id = id
        self.barcode = nil
        self.name = name
        self.shortName = shortName
        self.quantity = quantity
        self.listedUnitPrice = listedUnitPrice
        self.thumbnailStyle = thumbnailStyle
    }

    /// What a sample row costs at its listed price. Nil for a real row, whose only amounts are the cart's.
    var listedSubtotal: Money? {
        guard let listedUnitPrice else { return nil }
        return (try? listedUnitPrice.multiplied(by: quantity)) ?? listedUnitPrice
    }

    static let sampleItems = [
        PaymentItem(name: "Indomilk UHT Full Cream 850ml", shortName: "Milk", quantity: 1, listedUnitPrice: Money(amount: 20_000), thumbnailStyle: .milk),
        PaymentItem(name: "OneMed Duckbill Mask", shortName: "Mask", quantity: 2, listedUnitPrice: Money(amount: 54_300), thumbnailStyle: .mask),
        PaymentItem(name: "Royal Canin Cat Food Hair & Skin 400gr", shortName: "Cat", quantity: 1, listedUnitPrice: Money(amount: 110_000), thumbnailStyle: .petFood),
        PaymentItem(name: "La Fonte Spaghetti 100gr", shortName: "Pasta", quantity: 1, listedUnitPrice: Money(amount: 20_000), thumbnailStyle: .pasta),
        PaymentItem(name: "Royal Canin Cat Food Hair & Skin 400gr", shortName: "Cat", quantity: 1, listedUnitPrice: Money(amount: 110_000), thumbnailStyle: .petFood),
        PaymentItem(name: "Royal Canin Cat Food Hair & Skin 400gr", shortName: "Cat", quantity: 1, listedUnitPrice: Money(amount: 110_000), thumbnailStyle: .petFood)
    ]

    private static func shortName(for name: String) -> String {
        if name.contains("Indomilk") { return "Milk" }
        if name.contains("Indomie") { return "Mie" }
        if name.contains("Duckbill Mask") { return "Mask" }
        if name.contains("Spaghetti") { return "Pasta" }
        if name.contains("Royal Canin") { return "Cat" }
        return String(name.prefix(8))
    }

    private static func thumbnailStyle(for name: String) -> ProductThumbnailStyle {
        if name.contains("Indomilk") { return .milk }
        if name.contains("Indomie") { return .noodle }
        if name.contains("Duckbill Mask") { return .mask }
        if name.contains("Spaghetti") { return .pasta }
        if name.contains("Royal Canin") { return .petFood }
        return .generic
    }
}

private struct ProductThumbnailStyle {
    let background: Color
    let accent: Color
    let symbol: String

    static let milk = ProductThumbnailStyle(background: .white, accent: .blue, symbol: "drop.fill")
    static let noodle = ProductThumbnailStyle(background: .orange.opacity(0.16), accent: .red, symbol: "takeoutbag.and.cup.and.straw.fill")
    static let petFood = ProductThumbnailStyle(background: .white, accent: .brown, symbol: "pawprint.fill")
    static let pasta = ProductThumbnailStyle(background: .white, accent: .yellow, symbol: "fork.knife")
    static let mask = ProductThumbnailStyle(background: .white, accent: .teal, symbol: "cross.case.fill")
    static let generic = ProductThumbnailStyle(background: .white, accent: .primaryGreen, symbol: "shippingbox.fill")
}

/// The three figures the payment summary shows, so the card never takes them from three separate sums.
private struct PaymentAmounts {
    let subtotal: Money
    let discount: Money
    let total: Money
}

private func rupiah(_ amount: Money) -> String {
    let formatter = NumberFormatter()
    formatter.numberStyle = .currency
    formatter.currencySymbol = "Rp "
    formatter.currencyDecimalSeparator = ","
    formatter.currencyGroupingSeparator = "."
    formatter.maximumFractionDigits = 0
    formatter.minimumFractionDigits = 0

    return formatter.string(from: NSNumber(value: amount.amount)) ?? "Rp \(amount.amount)"
}

private func rupiahWithDecimals(_ amount: Money) -> String {
    let formatter = NumberFormatter()
    formatter.numberStyle = .decimal
    formatter.groupingSeparator = "."
    formatter.decimalSeparator = ","
    formatter.minimumFractionDigits = 2
    formatter.maximumFractionDigits = 2

    return "Rp \(formatter.string(from: NSNumber(value: amount.amount)) ?? "0,00")"
}

#Preview {
    let config = ModelConfiguration(isStoredInMemoryOnly: true)
    let container = try! ModelContainer(for: GroceryItem.self, ProductDefinition.self, configurations: config)

    return PaymentView()
        .modelContainer(container)
        .environmentObject(CartManager())
}
