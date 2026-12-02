import SwiftUI

struct QRCodeScreen: View {
    @EnvironmentObject private var connectionManager: CartServer

    @State private var showGuestConfirmation = false
    /// The JSON the QR encodes. It carries the pairing secret, so it is never shown or logged as text.
    @State private var qrPayload: String?

    var body: some View {
        ZStack {
            //bg color
            Color(red: 0.1, green: 0.35, blue: 0.15)
                .ignoresSafeArea()

            //bg pattern
            Image("WavePattern2")
                .resizable()
                .opacity(0.1)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                //logo
                HStack {
                    HStack(spacing: 4) {
                        Text("easy")
                            .font(
                                .system(
                                    size: 24,
                                    weight: .bold,
                                    design: .rounded
                                )
                            )
                            .foregroundColor(.white)
                        Text("cart")
                            .font(
                                .system(
                                    size: 24,
                                    weight: .bold,
                                    design: .rounded
                                )
                            )
                            .foregroundColor(.orange)
                    }
                    Spacer()
                }
                .padding(.horizontal, 40)
                .padding(.top, 30)

                //content
                Spacer()
                    .padding(.vertical)
                HStack {
                    VStack {
                        //title
                        VStack(alignment: .leading) {
                            Text("Welcome to")
                                .font(.system(.largeTitle, weight: .bold))
                                .foregroundColor(.primaryGreen)
                                .multilineTextAlignment(.center)
                            HStack(alignment: .bottom) {
                                Text("Grand")
                                    .font(
                                        .system(.largeTitle, weight: .bold)
                                    )
                                    .foregroundColor(.primaryGreen)
                                    .multilineTextAlignment(.center)
                                Text("NotSoLucky!")
                                    .font(
                                        .system(.largeTitle, weight: .bold)
                                    )
                                    .foregroundColor(.accent)
                                    .multilineTextAlignment(.center)
                            }

                            Spacer()
                                .padding()

                            Text("Cart")
                                .font(.system(.largeTitle, weight: .bold))
                            Text("#67")
                                .font(.system(size: 108, weight: .bold))

                        }

                        //subtitle
                        VStack(alignment: .leading) {
                            Text("Scan barcode here to connect your phone")
                                .font(.system(.body, weight: .medium))
                                .multilineTextAlignment(.center)
                            Text("EasyCart App")
                                .font(.system(.body, weight: .bold))
                                .multilineTextAlignment(.center)
                        }

                    }
                    Divider()
                        .padding(.horizontal, 32)

                    //QR
                    if let qrPayload {
                        QRCodeView(dataString: qrPayload)
                    } else {
                        Text("Preparing pairing code…")
                            .font(.system(.body, weight: .medium))
                            .foregroundColor(.primaryGreen)
                            .frame(width: 400, height: 400)
                    }

                }
                .padding()
                .background(Color.white)
                .clipShape(RoundedRectangle(cornerRadius: 16))

                Spacer()
                    .padding(.vertical)

                // confirmation for the phone that scanned the code
                if let pendingPeerID = connectionManager.pendingPeerID {
                    VStack(spacing: 14) {
                        Text("Phone \(pendingPeerID.uuidString.prefix(8)) wants to pair")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(.white)

                        HStack(spacing: 16) {
                            Button(action: {
                                connectionManager.rejectPairing()
                            }) {
                                Text("Reject")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundColor(.white)
                                    .frame(width: 130, height: 44)
                                    .overlay(
                                        Capsule()
                                            .stroke(Color.white.opacity(0.4), lineWidth: 1)
                                    )
                            }

                            Button(action: {
                                connectionManager.confirmPairing()
                            }) {
                                Text("Confirm")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundColor(.primaryGreen)
                                    .frame(width: 130, height: 44)
                                    .background(
                                        Capsule()
                                            .fill(Color.white)
                                    )
                            }
                        }
                    }
                    .padding(.bottom, 24)
                }

                //guest button
                Button(action: {
                    showGuestConfirmation = true
                }) {
                    Text("Continue as Guest")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(width: 280, height: 50)
                        .background(
                            Capsule()
                                .fill(
                                    Color(red: 0.15, green: 0.4, blue: 0.2)
                                )
                        )
                        .overlay(
                            Capsule()
                                .stroke(
                                    Color.white.opacity(0.2),
                                    lineWidth: 1
                                )
                        )
                        .shadow(
                            color: .black.opacity(0.2),
                            radius: 8,
                            x: 0,
                            y: 4
                        )
                }

                Spacer()

                if connectionManager.isPaired {
                    Button(action: {
                        connectionManager.unpair()
                    }) {
                        Text("Unpair phone")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundColor(.white.opacity(0.75))
                            .padding(.bottom, 24)
                    }
                }

            }
        }
        .onAppear {
            issueInvitation()
        }
        .onDisappear {
            qrPayload = nil
            connectionManager.revokeInvitation()
        }
        .alert("Guest Mode", isPresented: $showGuestConfirmation) {
            Button("Cancel", role: .cancel) {}
            Button("Continue") {
                connectionManager.enterGuestMode()
            }
        } message: {
            Text(
                "You will continue in guest mode without connecting to a phone."
            )
        }
    }
    /// Renders a fresh 90s invitation. Each appearance gets a new one, so a screenshot of an old code is useless.
    private func issueInvitation() {
        guard let invitation = connectionManager.makeInvitation(),
              let data = try? JSONEncoder().encode(invitation) else {
            qrPayload = nil
            return
        }
        qrPayload = String(decoding: data, as: UTF8.self)
    }
}

#Preview {
    QRCodeScreen().environmentObject(CartServer())
}
