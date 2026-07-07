//
//  ReceiptListView.swift
//  CH4-IOT-CART
//
//  Created by kiki on 07/07/26.
//

import SwiftUI
import SwiftData

struct ReceiptListView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Receipt.transactionDate, order: .reverse) private var receipts: [Receipt]
    @State private var searchText = ""
    
    var body: some View {
        NavigationView {
            ZStack {
                Color(red: 0.95, green: 0.97, blue: 0.95)
                    .ignoresSafeArea()
                
                VStack(spacing: 0) {
                    // Search
                    searchSection
                    
                    // Receipt list
                    receiptList
                }
            }
            .navigationTitle("Receipt")
            .navigationBarTitleDisplayMode(.large)
            .background(Color(red: 0.95, green: 0.97, blue: 0.95))
        }
    }
    
    // MARK: - Search
    private var searchSection: some View {
        HStack {
            Image(systemName: "magnifyingglass")
                .foregroundColor(.gray)
            
            TextField("Search receipts", text: $searchText)
                .textFieldStyle(PlainTextFieldStyle())
            
            if !searchText.isEmpty {
                Button(action: {
                    searchText = ""
                }) {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundColor(.gray)
                }
            }
            
            Image(systemName: "mic")
                .foregroundColor(.gray)
        }
        .padding(12)
        .background(Color(.systemGray5))
        .cornerRadius(10)
        .padding(.horizontal)
        .padding(.vertical, 12)
    }
    
    // MARK: - Receipt List
    private var receiptList: some View {
        ScrollView {
            VStack(spacing: 12) {
                if filteredReceipts.isEmpty {
                    emptyStateView
                        .padding(.top, 60)
                } else {
                    ForEach(filteredReceipts) { receipt in
                        NavigationLink(destination: ReceiptDetailView(receipt: receipt)) {
                            ReceiptRowView(receipt: receipt)
                                .padding(16)
                                .background(Color.white)
                                .cornerRadius(12)
                                .shadow(color: Color.black.opacity(0.03), radius: 8, x: 0, y: 2)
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
    
    // MARK: - Filtered Receipts
    private var filteredReceipts: [Receipt] {
        if searchText.isEmpty {
            return receipts
        }
        return receipts.filter { receipt in
            receipt.items.contains { $0.name.localizedCaseInsensitiveContains(searchText) }
        }
    }
}

// MARK: - Receipt Row View
struct ReceiptRowView: View {
    let receipt: Receipt
    
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Top row: Icon + Date
            HStack {
                // Wallet Icon
                Image(systemName: "wallet.pass.fill")
                    .font(.system(size: 20))
                    .foregroundColor(.green)
                    .frame(width: 40, height: 40)
                    .background(Color.green.opacity(0.1))
                    .cornerRadius(8)
                
                Spacer()
                
                // Date & Time
                Text(formatDate(receipt.transactionDate))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(.gray)
            }
            
            // Amount
            HStack {
                Text(formatCurrency(receipt.totalAmount))
                    .font(.system(size: 20, weight: .bold))
                    .foregroundColor(.black)
                
                Spacer()
                
                // See Details
                HStack(spacing: 4) {
                    Text("See details")
                        .font(.system(size: 14, weight: .medium))
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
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
