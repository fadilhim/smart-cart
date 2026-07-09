//
//  ReceiptListView.swift
//  CH4-IOT-CART
//

import SwiftUI
import SwiftData

struct ReceiptListView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Receipt.transactionDate, order: .reverse) private var receipts: [Receipt]
    
    var body: some View {
        // NOTE: If this view is already pushed from another screen that has a NavigationStack,
        // you can remove this NavigationStack wrapper to avoid double navigation bars.
        NavigationStack {
            ZStack {
                Color(red: 0.95, green: 0.97, blue: 0.95)
                    .ignoresSafeArea()
                
                VStack(spacing: 0) {
                    receiptList
                }
            }
            .toolbar(.hidden, for: .tabBar)
            .navigationTitle("Receipt")
            .navigationBarTitleDisplayMode(.large)
            .background(Color(red: 0.95, green: 0.97, blue: 0.95))
            .navigationDestination(for: Receipt.self) { receipt in
                ReceiptDetailView(receipt: receipt)
            }
        }
    }
    
    // MARK: - Receipt List
    private var receiptList: some View {
        ScrollView {
            VStack(spacing: 12) {
                if receipts.isEmpty {
                    emptyStateView
                        .padding(.top, 60)
                } else {
                    ForEach(receipts) { receipt in
                        NavigationLink(value: receipt) {
                            ReceiptRowView(receipt: receipt)
                                .padding(16)
                                .background(Color.white)
                                .cornerRadius(12)
                                .shadow(color: Color.black.opacity(0.03), radius: 8, x: 0, y: 2)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(PlainButtonStyle())
                    }
                }
            }
            .padding(.horizontal)
            .padding(.top, 8)
            .padding(.bottom, 20)
        }
    }
    
    // MARK: - Empty State
    private var emptyStateView: some View {
        VStack(spacing: 12) {
            Image(systemName: "tray")
                .font(.system(size: 50))
                .foregroundColor(.gray.opacity(0.5))
            
            Text("No receipts found")
                .font(.system(size: 16, weight: .medium))
                .foregroundColor(.gray)
        }
    }
}

// MARK: - Receipt Row View
struct ReceiptRowView: View {
    let receipt: Receipt
    
    var body: some View {
        VStack(alignment: .leading){
            //date
            Text(formatDate(receipt.transactionDate))
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(.gray)
            
            //devider
            Rectangle()
                .fill(Color.gray.opacity(0.2))
                .frame(height: 1)
                .padding(.vertical, 10)
            
            //content
            HStack(spacing: 16) {
                Image(systemName: "wallet.bifold.fill")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundColor(.black)
                
                Text(formatCurrency(receipt.totalAmount))
                    .font(.system(size: 17, weight: .bold))
                    .foregroundColor(.black)
                
                Spacer()
                
                HStack(spacing: 4) {
                    Text("See details")
                        .font(.system(size: 15, weight: .medium))
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                }
                .foregroundColor(Color(red: 0.15, green: 0.45, blue: 0.25))
            }
        }
    }
    
    private func formatDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "MMM d, yyyy · HH:mm"
        return formatter.string(from: date)
    }
    
    private func formatCurrency(_ amount: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = "IDR"
        formatter.currencySymbol = "Rp"
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = 0
        formatter.groupingSeparator = "."
        formatter.decimalSeparator = ","
        return formatter.string(from: NSNumber(value: amount)) ?? "Rp0"
    }
}

#Preview {
    ReceiptListView()
}

#Preview("With Static Mock Data") {
    let container = try! ModelContainer(
        for: Receipt.self, GroceryItem.self,
        configurations: ModelConfiguration(isStoredInMemoryOnly: true)
    )
    let context = container.mainContext
    
    MockData.setupDates()
    context.insert(MockData.receiptToday)
    context.insert(MockData.receiptToday2)
    context.insert(MockData.receiptYesterday)
    context.insert(MockData.receiptLastWeek)
    
    return ReceiptListView()
        .modelContainer(container)
}
