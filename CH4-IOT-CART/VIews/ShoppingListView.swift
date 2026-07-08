//
//  ShoppingListView.swift
//  CH4-IOT-CART
//
//  Created by kiki on 08/07/26.
//

import SwiftUI
import SwiftData

struct ShoppingListView: View {
    @ObservedObject var companion: CompanionClient
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    
    @Query(sort: \ShoppingListItem.createdAt, order: .forward)
    private var items: [ShoppingListItem]
    
    @State private var newItemName = ""
    @FocusState private var isTextFieldFocused: Bool
    
    var body: some View {
        ZStack {
            Color(red: 0.95, green: 0.97, blue: 0.95).ignoresSafeArea()
            
            VStack(spacing: 0) {
                // Header
                HStack {
                    Button(action: { dismiss() }) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundColor(.black)
                    }
                    
                    Text("Shopping List")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundColor(.black)
                    
                    Spacer()
                    
                    if !items.isEmpty {
                        Button(action: {
                            clearShoppingList()
                        }) {
                            Text("Clear")
                                .font(.system(size: 16, weight: .medium))
                                .foregroundColor(Color(red: 0.9, green: 0.3, blue: 0.3))
                        }
                    }
                    
                    Button(action: { dismiss() }) {
                        Image(systemName: "checkmark")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(8)
                            .background(Color(red: 0.15, green: 0.45, blue: 0.25))
                            .clipShape(Circle())
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 16)
                
                // Item count
                HStack {
                    Text("\(items.count) item\(items.count != 1 ? "s" : "")")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(.gray)
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
                
                if items.isEmpty {
                    VStack(spacing: 16) {
                        Image(systemName: "list.bullet.rectangle")
                            .font(.system(size: 48))
                            .foregroundColor(.gray.opacity(0.3))
                        
                        Text("Your shopping list is empty")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundColor(.black)
                        
                        Text("Start typing to add items")
                            .font(.system(size: 14, weight: .regular))
                            .foregroundColor(.gray)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                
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
        } catch {
            print("Error saving item: \(error)")
        }
    }
    
    private func removeShoppingItem(_ item: ShoppingListItem) {
        modelContext.delete(item)
        do {
            try modelContext.save()
        } catch {
            print("Error removing item: \(error)")
        }
    }
    
    private func clearShoppingList() {
        items.forEach { modelContext.delete($0) }
        do {
            try modelContext.save()
        } catch {
            print("Error clearing list: \(error)")
        }
    }
}
