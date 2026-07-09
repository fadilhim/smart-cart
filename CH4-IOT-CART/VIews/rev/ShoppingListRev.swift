//
//  ShoppingListRev.swift
//  CH4-IOT-CART
//
//  Created by kiki on 09/07/26.
//

import SwiftUI
import SwiftData

struct ShoppingListRev: View {
    @ObservedObject var companion: CompanionClient
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    
    @Query(sort: \ShoppingListItem.createdAt, order: .forward)
    private var items: [ShoppingListItem]
    
    @State private var newItemName = ""
    @FocusState private var isTextFieldFocused: Bool
    
    var body: some View {
        NavigationStack {
            ZStack {
                Color(red: 0.95, green: 0.97, blue: 0.95).ignoresSafeArea()
                
                VStack(spacing: 0) {
                    // List of items
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(items) { item in
                                HStack(spacing: 12) {
                                    Circle()
                                        .stroke(Color.gray.opacity(0.4), lineWidth: 2)
                                        .frame(width: 22, height: 22)
                                    
                                    Text(item.name)
                                        .font(.system(size: 17, weight: .regular))
                                        .foregroundColor(.black)
                                    
                                    Spacer()
                                }
                                .padding(.vertical, 14)
                                .padding(.horizontal, 16)
                                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                    Button(role: .destructive) {
                                        removeShoppingItem(item)
                                    } label: {
                                        Label("Delete", systemImage: "trash")
                                    }
                                }
                                
                                Divider()
                                    .padding(.leading, 50)
                            }
                            
                            // Input field - always visible at bottom
                            HStack(spacing: 12) {
                                Circle()
                                    .stroke(Color.gray.opacity(0.4), lineWidth: 2)
                                    .frame(width: 22, height: 22)
                                
                                TextField("Add an item", text: $newItemName)
                                    .font(.system(size: 17, weight: .regular))
                                    .focused($isTextFieldFocused)
                                    .onSubmit {
                                        addNewItem()
                                    }
                                    .submitLabel(.return)
                                
                                Spacer()
                            }
                            .padding(.vertical, 14)
                            .padding(.horizontal, 16)
                            .background(Color(red: 0.95, green: 0.97, blue: 0.95))
                        }
                    }
                }
                .padding(.top, 50)
            }
            .onAppear {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    isTextFieldFocused = true
                }
            }
            .navigationTitle("List")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    if !items.isEmpty {
                        Button(action: { clearShoppingList() }) {
                            Image(systemName: "multiply.circle")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundColor(.red)
                                .padding(4)
                        }
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(action: {
                        isTextFieldFocused = false
                        dismiss()
                    }) {
                        Image(systemName: "checkmark")
                            .font(.system(size: 18, weight: .semibold))
                            .padding(4)
                    }
                }
            }
        }
        
    }
    
    private func addNewItem() {
        let trimmedName = newItemName.trimmingCharacters(in: .whitespaces)
        guard !trimmedName.isEmpty else { return }
        
        let item = ShoppingListItem(name: trimmedName)
        modelContext.insert(item)
        
        do {
            try modelContext.save()
            newItemName = ""
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                isTextFieldFocused = true
            }
            
            companion.sendShoppingList()
            print("success add item")
        } catch {
            print("Error saving item: \(error)")
        }
    }
    
    private func removeShoppingItem(_ item: ShoppingListItem) {
        modelContext.delete(item)
        do {
            try modelContext.save()
            companion.sendShoppingList()
        } catch {
            print("Error removing item: \(error)")
        }
    }
    
    private func clearShoppingList() {
        items.forEach { modelContext.delete($0) }
        do {
            try modelContext.save()
            companion.sendShoppingList()
        } catch {
            print("Error clearing list: \(error)")
        }
    }
}
