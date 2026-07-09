//
//  CartListView.swift
//  CH4-IOT-CART
//
//  Created by kiki on 01/07/26.
//

import SwiftUI
import SwiftData

struct CartListView: View {
    @Query(sort: \GroceryItem.dateAdded, order: .reverse) private var items: [GroceryItem]
    
    var body: some View {
        VStack(spacing: 0) {
            
            // 1. SCROLLABLE ITEMS AREA
            ScrollView {
                VStack(spacing: 16) {
                    ForEach(items) { item in
                        let isDiscounted = item.name == "Indomie Goreng Ori"
                        let isSuggestedProduct = item.name == "La Fonte Spaghetti 100gr"
                        let hasPromotion = isDiscounted || isSuggestedProduct
                        
                        VStack(spacing: 0) {
                            HStack {
                                // Placeholder for your item image
                                Rectangle()
                                    .fill(Color.gray.opacity(0.2))
                                    .frame(width: 99, height: 99)
                                    .cornerRadius(8)
                                    .padding(.leading, 12)
                                    .padding(.vertical, 12)
                                    .padding(.trailing, 12)
                                
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(item.name)
                                        .font(.body)
                                        .foregroundColor(.text)
                                    
                                    // Custom minus/plus stepper
                                    HStack(spacing: 16) {
                                        Button(action: { print("Minus tapped") }) {
                                            Image(systemName: "minus")
                                                .font(.system(size: 16, weight: .bold))
                                                .foregroundColor(.black)
                                        }
                                        
                                        Text("1")
                                            .font(.body.weight(.bold))
                                        
                                        Button(action: { print("Plus tapped") }) {
                                            Image(systemName: "plus")
                                                .font(.system(size: 16, weight: .bold))
                                                .foregroundColor(.white) // White plus sign
                                                .frame(width: 32, height: 32) // Forces the background into a square
                                                .background(Color.accent) // Uses your orange accent color
                                                .clipShape(Circle()) // Rounds the square into a perfect circle
                                        }
                                    }
                                    .padding(.leading, 16)
                                    .padding(.trailing, 4)
                                    .padding(.vertical, 4)
                                    .overlay(
                                        Capsule().stroke(Color.gray.opacity(0.5), lineWidth: 1)
                                    )
                                }
                                
                                Spacer()
                                
                                // Formatted Price
                                Text("Rp \(item.price, specifier: "%.2f")")
                                    .font(.body.weight(.medium))
                                    .foregroundColor(.text)
                                    .padding(.trailing, 12)
                            }
                            .padding(.vertical, 8)
                            .padding(.horizontal, 0)
                            .background(
                                RoundedRectangle(cornerRadius: hasPromotion ? 12 : 0)
                                    .fill(Color.white)
                            )
                            
                            if isDiscounted {
                                Text("Buy 4 more, get 17% off")
                                    .font(.body.weight(.bold))
                                    .foregroundColor(.white)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 20)
                                    .padding(.top, 14)
                                    .padding(.bottom, 10)
                                    .background(Color.accent)
                                    .padding(.top, -6)
                            } else if isSuggestedProduct {
                                HStack(alignment: .center) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text("You Might Also Need")
                                            .font(.body)
                                            .foregroundColor(.white)
                                        
                                        Text("Parmesan Cheese Pasta")
                                            .font(.body.weight(.bold))
                                            .foregroundColor(.white)
                                    }
                                    
                                    Spacer()
                                    
                                    Button(action: { print("Find Product tapped") }) {
                                        Text("Find Product")
                                            .font(.body.weight(.bold))
                                            .foregroundColor(.accent)
                                            .padding(.horizontal, 18)
                                            .padding(.vertical, 10)
                                            .background(Color.white)
                                            .clipShape(Capsule())
                                    }
                                }
                                .padding(.horizontal, 20)
                                .padding(.top, 14)
                                .padding(.bottom, 14)
                                .background(Color.accent)
                                .padding(.top, -6)
                            }
                        }
                        .background(hasPromotion ? Color.accent : Color.white)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .overlay {
                            if hasPromotion {
                                RoundedRectangle(cornerRadius: 12)
                                    .stroke(Color.accent, lineWidth: 1.5)
                            }
                        }
                        
                        Divider()
                    }
                }
                .padding(24) // Internal padding inside the white card
                .background(Color.white)
                .cornerRadius(16)
                .padding(.horizontal, 40) // External padding keeping it off the screen edges
                .padding(.top, 20)
            }
            
            // 2. STICKY BOTTOM BAR
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Total")
                        .font(.body.weight(.bold))
                        .foregroundColor(.text)
                    
                    Text("Rp 133.600")
                        .font(.largeTitle.weight(.bold))
                        .foregroundColor(.primaryGreen)
                }
                
                Spacer()
                
                Button(action: {
                    print("Finish Shopping Tapped")
                }) {
                    Text("Finish Shopping")
                        .font(.body.weight(.semibold))
                        .foregroundColor(.white)
                        .padding(.vertical, 16)
                        .padding(.horizontal, 24)
                        .background(Color.primaryGreen)
                        .clipShape(Capsule()) // Makes the perfect pill shape
                }
            }
            .padding(.horizontal, 40)
            .padding(.vertical, 24)
            .background(Color.white)
            // This pushes the white background all the way through the iPad's bottom safe area
            .ignoresSafeArea(edges: .bottom)
        }
        // Ensure the background behind the scroll view matches the grey from your right-side ZStack
        .background(Color.tertiaryGrey)
    }
    
}
#Preview {
    // 1. Set up a temporary database just for the Canvas
    let config = ModelConfiguration(isStoredInMemoryOnly: true)
    let container = try! ModelContainer(for: GroceryItem.self, configurations: config)
    
    // 2. (Optional but recommended) Create some fake data so your list isn't empty!
    // Make sure the property names match your actual GroceryItem model
    let dummyItem1 = GroceryItem(name: "Indomilk UHT Full Cream 850ml", price: 20000.00)
    let dummyItem2 = GroceryItem(name: "Indomie Goreng Ori", price: 3600.00)
    let dummyItem3 = GroceryItem(name: "La Fonte Spaghetti 100gr", price: 20000.00)
    
    container.mainContext.insert(dummyItem1)
    container.mainContext.insert(dummyItem2)
    container.mainContext.insert(dummyItem3)
    
    
    // 3. Return the view attached to the temporary container
    return CartListView()
        .modelContainer(container)
}


