//
//  PaymentView.swift
//  cart_device
//
//  Created by Fadil Himawan on 08/07/26.
//

import SwiftUI

struct PaymentView: View {
    private let items = PaymentItem.sampleItems

    private let subtotal = 148_000
    private let discount = 3_000

    private var total: Int {
        subtotal - discount
    }

    var body: some View {
        ZStack {
            Image(.wavePattern2)
                .resizable()
                .scaledToFill()
                .opacity(0.05)
                .ignoresSafeArea()

            GeometryReader { proxy in
                VStack(alignment: .leading, spacing: 0) {
                    PaymentHeader()

                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .center, spacing: proxy.size.width * 0.03) {
                            orderSummary
                                .frame(maxWidth: proxy.size.width * 0.56)

                            CheckoutChoiceView()
                                .frame(maxWidth: .infinity)
                        }

                        ScrollView {
                            VStack(spacing: 24) {
                                orderSummary
                                CheckoutChoiceView()
                            }
                        }
                        .scrollIndicators(.hidden)
                    }
                    .padding(.horizontal, proxy.size.width * 0.045)
                    .padding(.bottom, proxy.size.height * 0.05)
                }
            }
        }
        .background(Color.tertiaryGrey)
    }

    private var orderSummary: some View {
        VStack(spacing: 12) {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(items) { item in
                        PaymentItemRow(item: item)

                        if item.id != items.last?.id {
                            Divider()
                        }
                    }
                }
            }
            .scrollIndicators(.hidden)
            .padding(.horizontal)
            .padding(.vertical, 10)
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            PaymentDetailsCard(subtotal: subtotal, discount: discount, total: total)
        }
    }
}

private struct PaymentHeader: View {
    var body: some View {
        HStack(spacing: 12) {
            Button(action: {}) {
                Image(systemName: "chevron.left")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .padding()
                    .background(.white.opacity(0.68), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Back")

            Text("Payment")
                .font(.headline.weight(.bold))
                .foregroundStyle(.primary)
        }
        .padding([.horizontal, .top])
        .padding(.bottom, 8)
    }
}

private struct PaymentItemRow: View {
    let item: PaymentItem

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            ProductThumbnail(style: item.thumbnailStyle, title: item.shortName)

            VStack(alignment: .leading, spacing: 8) {
                Text(item.name)
                    .font(.body)
                    .foregroundStyle(.primary)
                    .lineLimit(2)

                Text("x\(item.quantity)")
                    .font(.callout)
                    .foregroundStyle(.primary)
            }

            Spacer(minLength: 12)

            VStack(alignment: .trailing, spacing: 6) {
                if let originalPrice = item.originalUnitPrice, originalPrice > item.unitPrice {
                    HStack(spacing: 4) {
                        Text(rupiah(originalPrice * item.quantity))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .strikethrough()

                        Text(item.discountLabel)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 2)
                            .background(.orange.opacity(0.12), in: Capsule())
                    }
                }

                Text(rupiah(item.lineTotal))
                    .font(.body)
                    .foregroundStyle(.primary)
            }
        }
        .padding(.vertical, 16)
    }
}

private struct ProductThumbnail: View {
    let style: ProductThumbnailStyle
    let title: String

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(style.background)
                .shadow(color: .black.opacity(0.12), radius: 2, y: 1)

            VStack(spacing: 2) {
                Rectangle()
                    .fill(style.accent)
                    .aspectRatio(5, contentMode: .fit)

                Image(systemName: style.symbol)
                    .font(.title3)
                    .foregroundStyle(style.accent)
                    .padding(.vertical, 2)

                Text(title.uppercased())
                    .font(.caption2.weight(.bold))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.primary)
                    .minimumScaleFactor(0.65)
            }
            .padding(5)
        }
        .containerRelativeFrame(.horizontal, count: 12, span: 1, spacing: 0)
        .aspectRatio(0.72, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

private struct PaymentDetailsCard: View {
    let subtotal: Int
    let discount: Int
    let total: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Payment Details")
                .font(.headline.weight(.bold))

            detailRow("Subtotal", value: rupiah(subtotal))
            detailRow("Discounts", value: "- \(rupiah(discount))")

            Divider()

            HStack {
                Text("Subtotal")
                    .font(.headline.weight(.bold))

                Spacer()

                Text(rupiah(total))
                    .font(.headline.weight(.bold))
                    .foregroundStyle(Color.primaryGreen)
            }
        }
        .padding()
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func detailRow(_ title: String, value: String) -> some View {
        HStack {
            Text(title)
                .font(.callout)

            Spacer()

            Text(value)
                .font(.callout)
        }
        .foregroundStyle(.primary)
    }
}

private struct CheckoutChoiceView: View {
    var body: some View {
        VStack(spacing: 24) {
            VStack(spacing: 16) {
                Text("How would you like to\ncheck out?")
                    .font(.title.weight(.bold))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Color.primaryGreen)
                    .lineSpacing(2)

                Text("Pay with cash or card at the counter")
                    .font(.callout)
                    .foregroundStyle(Color.primaryGreen)

                CheckoutButton(title: "Cashier Checkout", systemImage: "person.fill", style: .secondary)
            }

            HStack(spacing: 14) {
                Divider()
                Text("or")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.secondary)
                Divider()
            }
            .padding(.horizontal)

            VStack(spacing: 16) {
                Text("Scan and pay instantly with QRIS")
                    .font(.callout)
                    .foregroundStyle(Color.primaryGreen)

                CheckoutButton(title: "Self Checkout", systemImage: "qrcode.viewfinder", style: .primary)
            }
        }
        .padding(.horizontal)
    }
}

private struct CheckoutButton: View {
    enum Style {
        case primary
        case secondary
    }

    let title: String
    let systemImage: String
    let style: Style

    var body: some View {
        Button(action: {}) {
            Label(title, systemImage: systemImage)
                .font(.headline.weight(.bold))
                .foregroundStyle(style == .primary ? .white : .primary)
                .frame(maxWidth: .infinity)
                .padding(.vertical)
                .background(background)
                .clipShape(Capsule())
                .shadow(color: .black.opacity(style == .primary ? 0.16 : 0.08), radius: 12, y: 8)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var background: some View {
        if style == .primary {
            Color.primaryGreen
        } else {
            LinearGradient(
                colors: [.white.opacity(0.8), .white.opacity(0.52)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }
}

private struct PaymentItem: Identifiable {
    let id = UUID()
    let name: String
    let shortName: String
    let quantity: Int
    let unitPrice: Int
    let originalUnitPrice: Int?
    let thumbnailStyle: ProductThumbnailStyle

    var lineTotal: Int {
        unitPrice * quantity
    }

    var discountLabel: String {
        guard let originalUnitPrice, originalUnitPrice > unitPrice else { return "" }

        let discount = Double(originalUnitPrice - unitPrice) / Double(originalUnitPrice)
        return discount.formatted(.percent.precision(.fractionLength(0)))
    }

    static let sampleItems = [
        PaymentItem(
            name: "Indomilk UHT Full Cream 850ml",
            shortName: "Milk",
            quantity: 1,
            unitPrice: 20_000,
            originalUnitPrice: nil,
            thumbnailStyle: .milk
        ),
        PaymentItem(
            name: "Indomie Goreng Ori",
            shortName: "Mie",
            quantity: 5,
            unitPrice: 3_000,
            originalUnitPrice: 3_600,
            thumbnailStyle: .noodle
        ),
        PaymentItem(
            name: "Royal Canin Cat Food Hair & Skin 400gr",
            shortName: "Cat",
            quantity: 1,
            unitPrice: 110_000,
            originalUnitPrice: nil,
            thumbnailStyle: .petFood
        ),
        PaymentItem(
            name: "Royal Canin Cat Food Hair & Skin 400gr",
            shortName: "Cat",
            quantity: 1,
            unitPrice: 110_000,
            originalUnitPrice: nil,
            thumbnailStyle: .petFood
        )
    ]
}

private struct ProductThumbnailStyle {
    let background: Color
    let accent: Color
    let symbol: String

    static let milk = ProductThumbnailStyle(background: .white, accent: .blue, symbol: "drop.fill")
    static let noodle = ProductThumbnailStyle(background: .orange.opacity(0.18), accent: .red, symbol: "takeoutbag.and.cup.and.straw.fill")
    static let petFood = ProductThumbnailStyle(background: .white, accent: .brown, symbol: "pawprint.fill")
}

private func rupiah(_ amount: Int) -> String {
    let formatter = NumberFormatter()
    formatter.numberStyle = .currency
    formatter.currencySymbol = "Rp "
    formatter.currencyDecimalSeparator = ","
    formatter.currencyGroupingSeparator = "."
    formatter.maximumFractionDigits = 0
    formatter.minimumFractionDigits = 0

    return formatter.string(from: NSNumber(value: amount)) ?? "Rp \(amount)"
}

#Preview {
    PaymentView()
}
