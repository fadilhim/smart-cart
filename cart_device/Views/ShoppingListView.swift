//
//  ShoppingListView.swift
//  CH4-IOT-CART
//
//  Created by Fadil Himawan on 07/07/26.
//

import SwiftUI

enum ShoppingFilter: String, CaseIterable {
    case all = "All Items"
    case remaining = "Remaining Items"
    case collected = "Collected Items"
}

struct ShoppingListView: View {
    @State private var items: [ShoppingItem] = [
        ShoppingItem(name: "Cat Food", isCollected: true),
        ShoppingItem(name: "Milk", isCollected: false),
        ShoppingItem(name: "Eggs", isCollected: false),
        ShoppingItem(name: "Bread", isCollected: false)
    ]

    @State private var selectedFilter: ShoppingFilter = .all

    var body: some View {
        ZStack {
            Color.gray.opacity(0.9).ignoresSafeArea()
            
            Image(.wavePattern2)
                .resizable()
                .opacity(0.05)
                .ignoresSafeArea()

            GeometryReader { geometry in
                VStack {
                    ShoppingHeaderView(onClose: {})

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
                            width: geometry.size.width * 0.2,
                            height: geometry.size.height
                        )

                        ChecklistView(
                            items: $items,
                            selectedFilter: $selectedFilter
                        )
                        .padding()
                        .frame(
                            width: geometry.size.width * 0.8,
                            height: geometry.size.height * 0.7
                        )
                        .background(.white)
                        //                        .padding(.trailing, 200)
                        //                        .clipShape(.capsule, 12)
                    }
                }
                .padding(38)
            }
            // FIXME: findout why this won't work
            .toolbar {
                ToolbarItem(placement: .navigation) {

                }

                ToolbarItem(placement: .topBarLeading) {
                    Text("EasyCart")
                }

                ToolbarItem(placement: .largeTitle) {
                    VStack {
                        Text("My Shopping List")
                        Text("See what's left on your shopping list")
                    }
                }
            }
        }
    }
}

#Preview {
    ShoppingListView()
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
                        .font(.system(size: 24, weight: .medium))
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
    @Binding var items: [ShoppingItem]
    @Binding var selectedFilter: ShoppingFilter
    @State private var newItemName = ""

    private var visibleItems: [ShoppingItem] {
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
                    if let index = items.firstIndex(where: { $0.id == item.id }) {
                        ChecklistRow(item: $items[index])
                            .listRowSeparator(.hidden)
                            .listRowBackground(Color.clear)
                    }
                }
                .onDelete(perform: deleteItems)

                HStack(spacing: 12) {
                    Image(systemName: "plus.circle")
                        .font(.system(size: 22))
                        .foregroundStyle(.primaryGreen)

                    TextField("Add new shopping item...", text: $newItemName)
                        .textFieldStyle(.plain)
                        .onSubmit(addItem)
                }
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Color.clear)
        }
    }

    private func addItem() {
        let trimmedName = newItemName.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !trimmedName.isEmpty else { return }

        items.append(ShoppingItem(name: trimmedName))
        newItemName = ""
    }

    private func deleteItems(at offsets: IndexSet) {
        let itemIDsToDelete = offsets.map { visibleItems[$0].id }
        items.removeAll { itemIDsToDelete.contains($0.id) }
    }
}

struct ChecklistRow: View {
    @Binding var item: ShoppingItem

    var body: some View {
        Button {
            item.isCollected.toggle()
        } label: {
            HStack(spacing: 12) {
                Image(
                    systemName: item.isCollected ? "checkmark.circle.fill" : "circle"
                )
                .font(.caption)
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
    @Binding var selectedFilter: ShoppingFilter

    let allCount: Int
    let remainingCount: Int
    let collectedCount: Int

    var body: some View {
        VStack(spacing: 24) {
            FilterButton(
                title: "All Items",
                count: allCount,
                isSelected: selectedFilter == .all
            ) {
                selectedFilter = .all
            }

            FilterButton(
                title: "Remaining Items",
                count: remainingCount,
                isSelected: selectedFilter == .remaining
            ) {
                selectedFilter = .remaining
            }

            FilterButton(
                title: "Collected Items",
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
    let title: String
    let count: Int
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                Text(title)
                    .font(.body)
                    .bold()

                Spacer()

                Text("\(count)")
                    .font(.body)
                    .bold()
            }
            .foregroundStyle(isSelected ? .white : Color.primaryGreen)
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .background(
                Capsule()
                    .fill(isSelected ? Color.primaryGreen : Color.clear)
            )
            .overlay {
                Capsule()
                    .stroke(Color.primaryGreen, lineWidth: isSelected ? 0 : 2)
            }
        }
        .buttonStyle(.plain)
    }
}
