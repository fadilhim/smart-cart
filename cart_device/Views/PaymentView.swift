//
//  PaymentView.swift
//  cart_device
//
//  Created by Fadil Himawan on 08/07/26.
//

import SwiftUI
import SwiftData

struct PaymentView: View {
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \GroceryItem.dateAdded, order: .reverse) private var cartItems: [GroceryItem]

    private var items: [PaymentItem] {
        let sourceItems = cartItems.isEmpty ? PaymentItem.sampleItems : cartItems.map { PaymentItem(item: $0) }
        return sourceItems
    }

    private var totalItems: Int {
        items.reduce(0) { $0 + $1.quantity }
    }

    private var subtotal: Double {
        items.reduce(0) { $0 + $1.originalLineTotal }
    }

    private var discount: Double {
        items.reduce(0) { $0 + $1.discountAmount }
    }

    private var total: Double {
        subtotal - discount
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
                            totalItems: totalItems,
                            subtotal: subtotal,
                            discount: discount,
                            total: total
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

            Text("Review Your Cart")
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
                    PaymentItemRow(item: item)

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
                if item.isDiscounted {
                    HStack(spacing: 6) {
                        Text(rupiahWithDecimals(item.originalLineTotal))
                            .font(.system(size: 16))
                            .foregroundStyle(.gray)
                            .strikethrough(true, color: .gray)

                        Text(item.discountLabel)
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Color.accent)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(Color.accent.opacity(0.18), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    }
                }

                Text(rupiahWithDecimals(item.lineTotal))
                    .font(.system(size: 21, weight: .regular))
                    .foregroundStyle(Color.text)
            }
        }
        .padding(.vertical, 26)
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
    let totalItems: Int
    let subtotal: Double
    let discount: Double
    let total: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Order Summary Cart #67")
                .font(.system(size: 25, weight: .bold))
                .foregroundStyle(Color.text)

            VStack(spacing: 16) {
                summaryRow("Total Items", value: "\(totalItems)")
                summaryRow("Subtotal", value: rupiah(subtotal))
                summaryRow("Discounts", value: "- \(rupiah(discount))")
            }

            Divider()
                .background(Color.black.opacity(0.22))

            HStack(alignment: .firstTextBaseline) {
                Text("Total")
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(Color.text)

                Spacer()

                Text(rupiah(total))
                    .font(.system(size: 29, weight: .bold))
                    .foregroundStyle(Color.primaryGreen)
            }
            .padding(.top, 2)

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
    let name: String
    let shortName: String
    let quantity: Int
    let unitPrice: Double
    let thumbnailStyle: ProductThumbnailStyle

    init(item: GroceryItem) {
        id = item.id.uuidString
        name = item.name
        shortName = Self.shortName(for: item.name)
        quantity = item.quantity
        unitPrice = item.price
        thumbnailStyle = Self.thumbnailStyle(for: item.name)
    }

    init(id: String = UUID().uuidString, name: String, shortName: String, quantity: Int, unitPrice: Double, thumbnailStyle: ProductThumbnailStyle) {
        self.id = id
        self.name = name
        self.shortName = shortName
        self.quantity = quantity
        self.unitPrice = unitPrice
        self.thumbnailStyle = thumbnailStyle
    }

    var originalLineTotal: Double {
        unitPrice * Double(quantity)
    }

    var lineTotal: Double {
        guard isDiscounted, let discountPercent else { return originalLineTotal }
        let multiplier = 1 - (Double(discountPercent) / 100)
        return (originalLineTotal * multiplier / 1000).rounded() * 1000
    }

    var discountAmount: Double {
        originalLineTotal - lineTotal
    }

    var isDiscounted: Bool {
        guard let requiredQuantity else { return false }
        return quantity >= requiredQuantity
    }

    var discountLabel: String {
        guard let discountPercent else { return "" }
        return "\(discountPercent)%"
    }

    private var requiredQuantity: Int? {
        if name == "OneMed Duckbill Mask" { return 2 }
        if name == "Indomie Goreng Ori" { return 5 }
        return nil
    }

    private var discountPercent: Int? {
        if name == "OneMed Duckbill Mask" { return 5 }
        if name == "Indomie Goreng Ori" { return 17 }
        return nil
    }

    static let sampleItems = [
        PaymentItem(name: "Indomilk UHT Full Cream 850ml", shortName: "Milk", quantity: 1, unitPrice: 20_000, thumbnailStyle: .milk),
        PaymentItem(name: "OneMed Duckbill Mask", shortName: "Mask", quantity: 2, unitPrice: 54_300, thumbnailStyle: .mask),
        PaymentItem(name: "Royal Canin Cat Food Hair & Skin 400gr", shortName: "Cat", quantity: 1, unitPrice: 110_000, thumbnailStyle: .petFood),
        PaymentItem(name: "La Fonte Spaghetti 100gr", shortName: "Pasta", quantity: 1, unitPrice: 20_000, thumbnailStyle: .pasta),
        PaymentItem(name: "Royal Canin Cat Food Hair & Skin 400gr", shortName: "Cat", quantity: 1, unitPrice: 110_000, thumbnailStyle: .petFood),
        PaymentItem(name: "Royal Canin Cat Food Hair & Skin 400gr", shortName: "Cat", quantity: 1, unitPrice: 110_000, thumbnailStyle: .petFood)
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

private func rupiah(_ amount: Double) -> String {
    let formatter = NumberFormatter()
    formatter.numberStyle = .currency
    formatter.currencySymbol = "Rp "
    formatter.currencyDecimalSeparator = ","
    formatter.currencyGroupingSeparator = "."
    formatter.maximumFractionDigits = 0
    formatter.minimumFractionDigits = 0

    return formatter.string(from: NSNumber(value: amount)) ?? "Rp \(Int(amount))"
}

private func rupiahWithDecimals(_ amount: Double) -> String {
    let formatter = NumberFormatter()
    formatter.numberStyle = .decimal
    formatter.groupingSeparator = "."
    formatter.decimalSeparator = ","
    formatter.minimumFractionDigits = 2
    formatter.maximumFractionDigits = 2

    return "Rp \(formatter.string(from: NSNumber(value: amount)) ?? "0,00")"
}

#Preview {
    let config = ModelConfiguration(isStoredInMemoryOnly: true)
    let container = try! ModelContainer(for: GroceryItem.self, ProductDefinition.self, configurations: config)

    return PaymentView()
        .modelContainer(container)
}
