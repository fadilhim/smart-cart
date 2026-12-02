import SwiftUI
import SwiftData
import SharedLogic

struct CashierAssignmentView: View {
    @Environment(\.modelContext) private var modelContext
    @EnvironmentObject private var connectionManager: CartServer

    let cashierNumber: Int
    let cartNumber: Int

    /// Why the cart could not be reset. The reset is only reported as done when the stored cart is empty.
    @State private var resetError: String?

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
        .alert("Could not reset the cart", isPresented: Binding(
            get: { resetError != nil },
            set: { if !$0 { resetError = nil } }
        )) {
            Button("OK", role: .cancel) { resetError = nil }
        } message: {
            Text(resetError ?? "")
        }
    }

    private func resetCartAndReturnToPairing() {
        guard let service = CartCommandService(context: modelContext) else {
            resetError = CartCommandServiceError.missingSession.message
            return
        }
        // Removals have to reach the phone, so the writer publishes through the connection this screen owns.
        service.publisher = connectionManager

        // Cart rows are a projection of the cart, so they are cleared by removing every line through the cart's
        // writer rather than by deleting rows behind its back. The domain caps a cart at 50 lines, so the work is
        // bounded, and each removal is checked: a partial clear must not look like a finished reset.
        do {
            for line in try service.snapshot().cart {
                let result = service.apply(.remove(
                    productID: ProductID(line.productID),
                    quantity: line.quantity,
                    source: .manualCorrection
                ))
                guard result.isPersisted else {
                    resetError = result.failureMessage
                    return
                }
            }
            // Only a stored cart that is confirmed empty lets the reset continue.
            guard try service.snapshot().cart.isEmpty else {
                resetError = "The cart could not be emptied. Try again."
                return
            }
        } catch let error as CartCommandServiceError {
            resetError = error.message
            return
        } catch {
            resetError = error.localizedDescription
            return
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
