//
//  ReceiptDetailView.swift
//  CH4-IOT-CART
//
//  Created by kiki on 07/07/26.
//

//
//  ReceiptDetailView.swift
//  CH4-IOT-CART
//

import SwiftUI

struct ReceiptDetailView: View {
    let receipt: Receipt
    
    var body: some View {
        ZStack {
            Color(red: 0.95, green: 0.97, blue: 0.95)
                .ignoresSafeArea()
            
            ScrollView {
                VStack(spacing: 0) {
                    // Receipt Paper with Wave Pattern
                    VStack(spacing: 0) {
                        // Store Info
                        storeInfoSection
                        
                        Divider()
                            .overlay(Color.gray.opacity(0.5))
                            .padding(.vertical, 16)
                        
                        // Date & Time
                        dateTimeSection
                        
                        Divider()
                            .overlay(Color.gray.opacity(0.5))
                            .padding(.vertical, 16)
                        
                        // Items List
                        itemsSection
                        
                        // Total
                        totalSection
                    }
                    .padding(24)
                    .background(
                        ZStack {
                            Color.white
                            Image("WavePattern")
                                .resizable()
                                .opacity(0.05)
                        }
                    )
                    .cornerRadius(12)
                    .shadow(color: Color.black.opacity(0.1), radius: 10, x: 0, y: 5)
                    .padding(.horizontal)
                    .padding(.vertical, 20)
                    
                    Spacer(minLength: 40)
                }
            }
        }
        .navigationTitle("Receipt Detail")
        .navigationBarTitleDisplayMode(.inline)
        .background(Color(red: 0.95, green: 0.97, blue: 0.95))
    }
    
    // MARK: - Store Info Section
    private var storeInfoSection: some View {
        VStack(spacing: 6) {
            Text("Kediri 27")
                .font(.system(size: 18, weight: .semibold))
            
            Text("Jl. Kediri No 27 Legian")
                .font(.system(size: 14))
                .foregroundColor(.gray)
            
            Text("Kec Kuta, Kab Badung, 80361")
                .font(.system(size: 14))
                .foregroundColor(.gray)
        }
        .multilineTextAlignment(.center)
        .padding(.bottom, 8)
    }
    
    // MARK: - Date & Time Section
    private var dateTimeSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Date:")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(.gray)
                Spacer()
                Text(formatDate(receipt.transactionDate))
                    .font(.system(size: 14, weight: .medium))
            }
            
            HStack {
                Text("Time:")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(.gray)
                Spacer()
                Text(formatTime(receipt.transactionDate))
                    .font(.system(size: 14, weight: .medium))
            }
        }
    }
    
    // MARK: - Items Section
    private var itemsSection: some View {
        VStack(spacing: 12) {
            ForEach(receipt.items) { item in
                HStack(alignment: .top, spacing: 12) {
                    // Item Name
                    Text(item.name)
                        .font(.system(size: 14))
                        .frame(width: 140, alignment: .leading)
                    
                    // Quantity
                    Text("\(item.quantity)")
                        .font(.system(size: 14, weight: .medium))
                        .frame(width: 30, alignment: .center)
                        .monospacedDigit()
                    
                    // Unit Price
                    Text(formatCurrencySimple(item.price))
                        .font(.system(size: 14))
                        .frame(width: 70, alignment: .trailing)
                        .monospacedDigit()
                    
                    // Total Price
                    Text(formatCurrencySimple(item.price * Double(item.quantity)))
                        .font(.system(size: 14, weight: .medium))
                        .frame(alignment: .trailing)
                        .monospacedDigit()
                }
            }
        }
    }
    
    // MARK: - Total Section
    private var totalSection: some View {
        HStack {
            Spacer()
            
            Text("Total Price :")
                .font(.system(size: 16, weight: .bold))
            
            Spacer()
            
            Text(formatCurrencySimple(receipt.totalAmount))
                .font(.system(size: 16, weight: .bold))
                .monospacedDigit()
        }
        .padding(.top, 12)
    }
    
    // MARK: - Formatters
    private func formatDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "dd MMMM yyyy"
        return formatter.string(from: date)
    }
    
    private func formatTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH.mm"
        return formatter.string(from: date)
    }
    
    private func formatCurrencySimple(_ amount: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = 0
        formatter.groupingSeparator = ","
        formatter.decimalSeparator = "."
        return formatter.string(from: NSNumber(value: amount)) ?? "0"
    }
}

#Preview {
    NavigationView {
        ReceiptDetailView(receipt: MockData.receiptToday)
    }
}
