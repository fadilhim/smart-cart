import SwiftUI
import SwiftData
import SharedLogic

struct CashierAssignmentView: View {
    @Environment(\.modelContext) private var modelContext
    @EnvironmentObject private var connectionManager: CartServer

    let cashierNumber: Int
    let cartNumber: Int

    init(cashierNumber: Int = 3, cartNumber: Int = 67) {
        self.cashierNumber = cashierNumber
        self.cartNumber = cartNumber
    }

    var body: some View {
        ZStack {
            Color.primaryGreen.ignoresSafeArea()

            Image(.wavePattern2)
                .resizable()
                .scaledToFill()
                .opacity(0.10)
                .ignoresSafeArea()

            VStack(spacing: 68) {
                HStack(spacing: 28) {
                    VStack(alignment: .leading) {
                        Text("Proceed to the assigned cashier\nto complete your payment.")
                            .font(.system(size: 24, weight: .bold))
                            .foregroundStyle(Color.primaryGreen)
                            .lineSpacing(3)

                        Spacer()

                        Text("CASHIER \(cashierNumber)")
                            .font(.system(size: 50, weight: .bold))
                            .foregroundStyle(Color.text)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    Divider()
                        .background(Color.black.opacity(0.18))

                    VStack(alignment: .trailing) {
                        Text("Please provide this\ncart number to the\ncashier")
                            .font(.system(size: 13, weight: .regular))
                            .foregroundStyle(Color.text)
                            .frame(maxWidth: .infinity, alignment: .leading)

                        Spacer()

                        VStack(alignment: .trailing, spacing: 0) {
                            Text("Cart")
                                .font(.system(size: 24, weight: .bold))
                                .foregroundStyle(Color.text)

                            Text("#\(cartNumber)")
                                .font(.system(size: 48, weight: .bold))
                                .foregroundStyle(Color.text)
                        }
                        .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .frame(width: 150)
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 22)
                .frame(width: 570, height: 320)
                .background(Color.tertiaryGrey, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                Button(action: resetCartAndReturnToPairing) {
                    Text("Reset Cart")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 280, height: 50)
                        .background(Color.white.opacity(0.12), in: Capsule())
                        .overlay(
                            Capsule()
                                .stroke(Color.white.opacity(0.22), lineWidth: 1)
                        )
                        .shadow(color: .black.opacity(0.2), radius: 8, x: 0, y: 4)
                }
                .buttonStyle(.plain)
            }
        }
        .navigationBarBackButtonHidden(true)
    }

    private func resetCartAndReturnToPairing() {
        // Cart rows are a projection of the cart, so they are cleared by removing every line through the
        // cart's writer rather than by deleting rows behind its back. The domain caps a cart at 50 lines, so
        // this bounded loop is at most 50 commands; each one is written before the next is read.
        if let service = CartCommandService(context: modelContext) {
            for line in service.snapshot().cart {
                service.apply(.remove(
                    productID: ProductID(line.productID),
                    quantity: line.quantity,
                    source: .manualCorrection
                ))
            }
        } else {
            print("Failed to reset cart: no active cart session")
        }

        // The shopping list is not part of the cart, so it is still cleared directly.
        do {
            let shoppingListDescriptor = FetchDescriptor<ShoppingListItem>()
            let shoppingListItems = try modelContext.fetch(shoppingListDescriptor)
            shoppingListItems.forEach { modelContext.delete($0) }

            try modelContext.save()
        } catch {
            print("Failed to reset cart: \(error)")
        }

        connectionManager.disconnect()
    }
}

#Preview {
    CashierAssignmentView()
}
