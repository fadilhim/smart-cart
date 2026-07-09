//
//  ShoppingListPreview.swift
//  CH4-IOT-CART
//
//  Created by kiki on 08/07/26.
//

import SwiftUI
import SwiftData

struct ShoppingListPreview: View {
    @ObservedObject var companion: CompanionClient
    @State private var navigateToList = false
    
    @Query(sort: \ShoppingListItem.createdAt, order: .forward)
    private var items: [ShoppingListItem]
    
//    var items: [ShoppingListItem] {
//        companion.shoppingListItems
//    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                HStack(spacing: 8) {
                    Image(systemName: "list.bullet.clipboard")
                        .font(.body)
                        .fontWeight(.bold)
                        .foregroundColor(.black)
                    Text("Shopping List")
                        .font(.body)
                        .fontWeight(.bold)
                        .foregroundColor(.black)
                }
                
                Spacer()
                
                Text("\(items.count) item\(items.count != 1 ? "s" : "")")
                    .font(.subheadline)
                    .foregroundColor(.gray)
            }
            
            Button(action: {
                navigateToList = true
            }) {
                ZStack {
                    RoundedRectangle(cornerRadius: 16)
                        .fill(Color.white)
                        .shadow(color: Color.black.opacity(0.05), radius: 5, x: 0, y: 2)
                    
                    if items.isEmpty {
                        VStack(spacing: 12) {
                            Text("Your shopping list is empty")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundColor(.black)
                            
                            Text("Add an item to get started.")
                                .font(.system(size: 14, weight: .regular))
                                .foregroundColor(.gray)
                            
                            HStack(spacing: 8) {
                                Image(systemName: "plus.circle.fill")
                                    .font(.system(size: 16, weight: .semibold))
                                Text("Add Item")
                                    .font(.system(size: 16, weight: .semibold))
                            }
                            .foregroundColor(.white)
                            .padding(.horizontal, 20)
                            .padding(.vertical, 12)
                            .background(
                                Capsule()
                                    .fill(Color(red: 0.15, green: 0.45, blue: 0.25))
                            )
                            .shadow(color: Color.black.opacity(0.15), radius: 4, x: 0, y: 2)
                        }
                        .padding(.vertical, 40)
                        .frame(maxWidth: .infinity)
                    } else {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(items.prefix(5).enumerated()), id: \.element.id) { index, item in
                                HStack(spacing: 12) {
                                    Image(systemName: item.isCollected ? "checkmark.circle.fill" : "circle")
                                        .font(.system(size: 20, weight: .medium))
                                        .foregroundColor(item.isCollected ? Color(red: 0.15, green: 0.45, blue: 0.25) : .gray.opacity(0.6))
                                    
                                    Text(item.name)
                                        .font(.system(size: 16))
                                        .strikethrough(item.isCollected)
                                        .foregroundColor(item.isCollected ? .gray : .black)
                                    
                                    Spacer()
                                }
                                .padding(.vertical, 12)
                                .padding(.horizontal, 16)
                                
                                if index < min(items.count, 5) - 1 {
                                    Divider()
                                        .padding(.leading, 48)
                                }
                            }
                            
                            if items.count > 5 {
                                HStack {
                                    Text("+\(items.count - 5) more")
                                        .font(.system(size: 14, weight: .medium))
                                        .foregroundColor(.gray)
                                    Spacer()
                                }
                                .padding(.vertical, 8)
                                .padding(.horizontal, 16)
                            }
                        }
                        
                        HStack {
                            Spacer()
                            Image(systemName: "arrow.up.right.and.arrow.down.left")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundColor(.gray)
                                .padding(.trailing, 15)
                                .padding(.top, 12)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        
                    }
                }
            }
            .buttonStyle(PlainButtonStyle())
        }
        .navigationDestination(isPresented: $navigateToList) {
            ShoppingListView(companion: companion)
        }
    }
}
