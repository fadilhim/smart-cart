//
//  ShoppingListView.swift
//  CH4-IOT-CART
//
//  Created by Fadil Himawan on 07/07/26.
//

import SwiftUI
import SwiftData

enum ShoppingFilter: String, CaseIterable {
    case all = "All Items"
    case remaining = "Remaining Items"
    case collected = "Collected Items"
}

struct ShoppingListView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @Query(sort: \ShoppingListItem.createdAt, order: .forward)
    private var items: [ShoppingListItem]

    @State private var selectedFilter: ShoppingFilter = .all

    var body: some View {
        ZStack {
            Color.tertiaryGrey.ignoresSafeArea()
            
            Image(.wavePattern2)
                .resizable()
                .opacity(0.05)
                .ignoresSafeArea()

            GeometryReader { geometry in
                HStack(alignment: .top) {
                    ShoppingSidebar(
                        selectedFilter: $selectedFilter,
                        allCount: items.count,
                        remainingCount: items.filter {
                            !$0.isCollected
                        }.count,
                        collectedCount: items
                            .filter { $0.isCollected }.count
                    )
                    .frame(
                        width: geometry.size.width * (dynamicTypeSize.isAccessibilitySize ? 0.28 : 0.2),
                        height: geometry.size.height
                    )

                    ChecklistView(
                        items: items,
                        selectedFilter: $selectedFilter,
                        addable: false
                    )
                    .padding()
                    .background(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                }
                .padding(.horizontal)
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    HStack(spacing: 0) {
                        Text("easy")
                            .font(.headline.bold())
                            .foregroundStyle(Color.green)

                        Text("cart")
                            .font(.headline.bold())
                            .foregroundStyle(Color.orange)
                    }
                    .fixedSize()
                }
                .sharedBackgroundVisibility(.hidden)
                
//                ToolbarItem(placement: .topBarLeading) {
//                    Image("easycart-logo")
//                        .resizable()
//                        .scaledToFit()
//                        .frame(height: 24)
//                }

                ToolbarItem(placement: .principal) {
                    VStack(spacing: 4) {
                        Text("My Shopping List")
                            .font(.title.bold())
                            .foregroundStyle(.primaryGreen)

                        if !dynamicTypeSize.isAccessibilitySize {
                            Text("See what's left on your shopping list")
                                .font(.subheadline)
                                .foregroundStyle(.black.opacity(0.8))
                        }
                    }
                }

                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        // close action
                    } label: {
                        Image(systemName: "xmark")
                            .font(.title2.weight(.medium))
                            .foregroundStyle(.black)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

#Preview {
    NavigationStack {
        ShoppingListView()
    }
}

struct ShoppingHeaderView: View {
    var onClose: () -> Void

    var body: some View {
        ZStack {
            // Center title
            VStack(spacing: 4) {
                Text("My Shopping List")
                    .font(.title)
                    .bold()
                    .foregroundStyle(.primaryGreen)

                Text("See what's left on your shopping list")
                    .font(.subheadline)
                    .foregroundStyle(.black.opacity(0.8))
            }

            // Left logo and right close button
            HStack {
                HStack(spacing: 0) {
                    Text("easy")
                        .font(.headline.bold())
                        .foregroundStyle(Color.green)

                    Text("cart")
                        .font(.headline.bold())
                        .foregroundStyle(Color.orange)
                }

                Spacer()

                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.title2.weight(.medium))
                        .foregroundStyle(.black)
                        .frame(width: 46, height: 46)
                        .background(.white.opacity(0.5))
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 40)
        .padding(.top, 28)
        .padding(.bottom, 20)
    }
}

struct ChecklistView: View {
    @Environment(\.modelContext) private var modelContext

    let items: [ShoppingListItem]
    @Binding var selectedFilter: ShoppingFilter
    @State private var newItemName = ""
    
    var addable: Bool

    private var visibleItems: [ShoppingListItem] {
        switch selectedFilter {
        case .all:
            return items
        case .remaining:
            return items.filter { !$0.isCollected }
        case .collected:
            return items.filter { $0.isCollected }
        }
    }

    var body: some View {
        VStack(alignment: .leading) {
            Text("Collected Items")
                .font(.title3)
                .fontWeight(.bold)
                .foregroundStyle(.primaryGreen)

            List {
                ForEach(visibleItems) { item in
                    ChecklistRow(item: item)
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                }
                .onDelete(perform: deleteItems)

                if addable {
                    HStack(spacing: 12) {
                        Image(systemName: "plus.circle")
                            .font(.title2)
                            .foregroundStyle(.primaryGreen)

                        TextField("Add new shopping item...", text: $newItemName)
                            .textFieldStyle(.plain)
                            .onSubmit(addItem)
                    }
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Color.clear)
        }
    }

    private func addItem() {
        let trimmedName = newItemName.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !trimmedName.isEmpty else { return }

        let item = ShoppingListItem(name: trimmedName)
        modelContext.insert(item)

        do {
            try modelContext.save()
            newItemName = ""
        } catch {
            print("Error saving shopping list item: \(error)")
        }
    }

    private func deleteItems(at offsets: IndexSet) {
        for offset in offsets {
            modelContext.delete(visibleItems[offset])
        }

        do {
            try modelContext.save()
        } catch {
            print("Error deleting shopping list items: \(error)")
        }
    }
}

struct ChecklistRow: View {
    @Bindable var item: ShoppingListItem

    var body: some View {
        Button {
            item.isCollected.toggle()
        } label: {
            HStack {
                Image(
                    systemName: item.isCollected ? "checkmark.circle.fill" : "circle"
                )
                .font(.title)
                .foregroundStyle(item.isCollected ? .orange : .gray)

                Text(item.name)
                    .foregroundStyle(.primary)
                    .strikethrough(item.isCollected)
                    .opacity(item.isCollected ? 0.6 : 1)

                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct ShoppingSidebar: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @Binding var selectedFilter: ShoppingFilter

    let allCount: Int
    let remainingCount: Int
    let collectedCount: Int

    var body: some View {
        VStack(spacing: 24) {
            FilterButton(
                title: dynamicTypeSize.isAccessibilitySize ? "All" : "All Items",
                count: allCount,
                isSelected: selectedFilter == .all
            ) {
                selectedFilter = .all
            }

            FilterButton(
                title: dynamicTypeSize.isAccessibilitySize ? "Left" : "Remaining Items",
                count: remainingCount,
                isSelected: selectedFilter == .remaining
            ) {
                selectedFilter = .remaining
            }

            FilterButton(
                title: dynamicTypeSize.isAccessibilitySize ? "Done" : "Collected Items",
                count: collectedCount,
                isSelected: selectedFilter == .collected
            ) {
                selectedFilter = .collected
            }

            Spacer()
            
            
        }
    }
}

struct FilterButton: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let title: String
    let count: Int
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(title)
                        Text("\(count)")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    HStack {
                        Text(title)

                        Spacer()

                        Text("\(count)")
                    }
                }
            }
            .font(.body.weight(.bold))
            .foregroundStyle(isSelected ? .white : Color.primaryGreen)
            .padding(.horizontal, dynamicTypeSize.isAccessibilitySize ? 20 : 18)
            .padding(.vertical, dynamicTypeSize.isAccessibilitySize ? 18 : 14)
            .background(
                RoundedRectangle(cornerRadius: dynamicTypeSize.isAccessibilitySize ? 28 : 999)
                    .fill(isSelected ? Color.primaryGreen : Color.white)
            )
            .overlay {
                RoundedRectangle(cornerRadius: dynamicTypeSize.isAccessibilitySize ? 28 : 999)
                    .stroke(Color.primaryGreen, lineWidth: isSelected ? 0 : 2)
            }
        }
        .buttonStyle(.plain)
    }
}
