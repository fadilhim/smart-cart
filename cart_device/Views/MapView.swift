//
//  MapView.swift
//  cart_device
//
//  Created by Fadil Himawan on 08/07/26.
//

import SwiftUI

enum StoreCategory: String, CaseIterable, Identifiable {
    case freshProduce = "Fresh Produce"
    case meatSeafood = "Meat & Seafood"
    case dairyEggs = "Dairy & Eggs"
    case grocery = "Grocery"
    case baby = "Baby"
    case petCare = "Pet Care"
    case personalCare = "Personal Care"
    case household = "Household"
    case beverages = "Beverages"
    case snacks = "Snacks"
    case frozenFood = "Frozen Food"
    case wineSpirits = "Wine & Spirits"
    case bakery = "Bakery"
    case pharmacy = "Pharmacy"

    var id: String { rawValue }

    var accessibilityTitle: String {
        switch self {
        case .freshProduce:
            return "Produce"
        case .meatSeafood:
            return "Meat"
        case .dairyEggs:
            return "Dairy"
        case .grocery:
            return "Grocery"
        case .baby:
            return "Baby"
        case .petCare:
            return "Pets"
        case .personalCare:
            return "Care"
        case .household:
            return "Home"
        case .beverages:
            return "Drinks"
        case .snacks:
            return "Snacks"
        case .frozenFood:
            return "Frozen"
        case .wineSpirits:
            return "Wine"
        case .bakery:
            return "Bakery"
        case .pharmacy:
            return "Pharmacy"
        }
    }

    var description: String {
        switch self {
        case .freshProduce:
            return "Fresh fruits, vegetables, herbs, and salads"
        case .meatSeafood:
            return "Butcher, poultry, seafood, and deli cuts"
        case .dairyEggs:
            return "Milk, cheese, yogurt, eggs, and cream"
        case .grocery:
            return "Pantry essentials, canned goods, sauces, and grains"
        case .baby:
            return "Diapers, wipes, formula, and baby care"
        case .petCare:
            return "Pet food, litter, treats, and pet supplies"
        case .personalCare:
            return "Health, beauty, hygiene, and toiletries"
        case .household:
            return "Cleaning supplies, paper goods, and home basics"
        case .beverages:
            return "Juices, soda, water, coffee, and tea"
        case .snacks:
            return "Chips, cookies, chocolate, popcorn, and confectionery"
        case .frozenFood:
            return "Frozen meals, vegetables, desserts, and ice cream"
        case .wineSpirits:
            return "Wine, spirits, beer, and mixers"
        case .bakery:
            return "Bread, cakes, pastries, and baked goods"
        case .pharmacy:
            return "Over-the-counter medicine, vitamins, and first aid"
        }
    }

    var zoneIDs: Set<String> {
        switch self {
        case .freshProduce:
            return ["produce-left", "produce-front"]
        case .meatSeafood:
            return ["meat-top", "meat-right"]
        case .dairyEggs:
            return ["dairy-top", "dairy-right"]
        case .grocery:
            return ["grocery-1", "grocery-2", "grocery-side-1", "grocery-side-2"]
        case .baby:
            return ["baby-aisle"]
        case .petCare:
            return ["pet-aisle"]
        case .personalCare:
            return ["personal-care", "personal-care-2"]
        case .household:
            return ["household", "household-2"]
        case .beverages:
            return ["beverages-1", "beverages-2"]
        case .snacks:
            return ["snacks-1", "snacks-2", "snacks-3"]
        case .frozenFood:
            return ["frozen-1", "frozen-2"]
        case .wineSpirits:
            return ["wine-spirits"]
        case .bakery:
            return ["bakery"]
        case .pharmacy:
            return ["pharmacy"]
        }
    }

    var tooltipPosition: UnitPoint {
        switch self {
        case .freshProduce:
            return UnitPoint(x: 0.18, y: 0.48)
        case .meatSeafood:
            return UnitPoint(x: 0.76, y: 0.16)
        case .dairyEggs:
            return UnitPoint(x: 0.61, y: 0.20)
        case .grocery:
            return UnitPoint(x: 0.50, y: 0.47)
        case .baby:
            return UnitPoint(x: 0.36, y: 0.46)
        case .petCare:
            return UnitPoint(x: 0.73, y: 0.45)
        case .personalCare:
            return UnitPoint(x: 0.78, y: 0.62)
        case .household:
            return UnitPoint(x: 0.87, y: 0.37)
        case .beverages:
            return UnitPoint(x: 0.45, y: 0.83)
        case .snacks:
            return UnitPoint(x: 0.57, y: 0.74)
        case .frozenFood:
            return UnitPoint(x: 0.34, y: 0.78)
        case .wineSpirits:
            return UnitPoint(x: 0.75, y: 0.77)
        case .bakery:
            return UnitPoint(x: 0.22, y: 0.72)
        case .pharmacy:
            return UnitPoint(x: 0.91, y: 0.71)
        }
    }
}

private struct StoreShelf: Identifiable {
    let id: String
    let x: CGFloat
    let y: CGFloat
    let width: CGFloat
    let height: CGFloat
    let cornerRadius: CGFloat

    init(
        _ id: String,
        x: CGFloat,
        y: CGFloat,
        width: CGFloat,
        height: CGFloat,
        cornerRadius: CGFloat = 3
    ) {
        self.id = id
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.cornerRadius = cornerRadius
    }
}

struct MapView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @State private var selectedCategory: StoreCategory = .freshProduce

    private let columns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    var body: some View {
        ZStack {
            Color(red: 0.91, green: 0.92, blue: 0.91)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                MapHeaderView()
                    .padding(.horizontal, 36)
                    .padding(.top, 28)

                HStack(alignment: .top, spacing: 28) {
                    VStack(alignment: .leading, spacing: 14) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(dynamicTypeSize.isAccessibilitySize ? "Find items" : "What are you looking for?")
                                .font(.title.weight(.bold))
                                .foregroundStyle(Color.primaryGreen)

                            Text(dynamicTypeSize.isAccessibilitySize ? "Tap a category" : "Tap on a category or aisle to see products")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.black.opacity(0.62))
                        }

                        LazyVGrid(columns: columns, alignment: .leading, spacing: 10) {
                            ForEach(StoreCategory.allCases) { category in
                                CategoryPill(
                                    category: category,
                                    isSelected: selectedCategory == category
                                ) {
                                    withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                                        selectedCategory = category
                                    }
                                }
                            }
                        }
                    }
                    .frame(width: dynamicTypeSize.isAccessibilitySize ? 440 : 360, alignment: .topLeading)

                    StoreMapCanvas(selectedCategory: selectedCategory) { category in
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                            selectedCategory = category
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .padding(.horizontal, 36)
                .padding(.top, 16)
                .padding(.bottom, 34)
            }
        }
    }
}

private struct MapHeaderView: View {
    var body: some View {
        HStack(alignment: .top) {
            HStack(spacing: 0) {
                Text("easy")
                    .foregroundStyle(Color.primaryGreen)
                Text("cart")
                    .foregroundStyle(Color.accent)
            }
            .font(.caption.weight(.bold))

            Spacer()

            Button {} label: {
                Image(systemName: "xmark")
                    .font(.body.weight(.medium))
                    .foregroundStyle(.black.opacity(0.75))
                    .frame(width: 34, height: 34)
                    .background(.white.opacity(0.35), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close map")
        }
    }
}

private struct CategoryPill: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let category: StoreCategory
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Circle()
                    .fill(isSelected ? .white : Color.primaryGreen)
                    .frame(width: 8, height: 8)

                Text(dynamicTypeSize.isAccessibilitySize ? category.accessibilityTitle : category.rawValue)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.78)
            }
            .foregroundStyle(isSelected ? .white : Color.primaryGreen)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background {
                Capsule()
                    .fill(isSelected ? Color.primaryGreen : .clear)
            }
            .overlay {
                Capsule()
                    .stroke(Color.primaryGreen, lineWidth: 1.7)
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(category.rawValue)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct StoreMapCanvas: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let selectedCategory: StoreCategory
    let onCategoryTap: (StoreCategory) -> Void

    private let shelves: [StoreShelf] = [
        StoreShelf("meat-top", x: 0.32, y: 0.16, width: 0.045, height: 0.13),
        StoreShelf("dairy-top", x: 0.40, y: 0.16, width: 0.045, height: 0.13),
        StoreShelf("dairy-right", x: 0.48, y: 0.16, width: 0.045, height: 0.13),
        StoreShelf("grocery-1", x: 0.56, y: 0.16, width: 0.045, height: 0.13),
        StoreShelf("grocery-2", x: 0.64, y: 0.16, width: 0.045, height: 0.13),
        StoreShelf("pet-aisle", x: 0.76, y: 0.16, width: 0.045, height: 0.13),
        StoreShelf("household", x: 0.84, y: 0.16, width: 0.045, height: 0.13),
        StoreShelf("produce-left", x: 0.24, y: 0.39, width: 0.075, height: 0.18),
        StoreShelf("produce-front", x: 0.24, y: 0.60, width: 0.075, height: 0.18),
        StoreShelf("baby-aisle", x: 0.34, y: 0.48, width: 0.04, height: 0.32),
        StoreShelf("grocery-side-1", x: 0.42, y: 0.48, width: 0.04, height: 0.32),
        StoreShelf("grocery-side-2", x: 0.50, y: 0.48, width: 0.04, height: 0.32),
        StoreShelf("beverages-1", x: 0.58, y: 0.48, width: 0.04, height: 0.32),
        StoreShelf("beverages-2", x: 0.66, y: 0.48, width: 0.04, height: 0.32),
        StoreShelf("pharmacy", x: 0.74, y: 0.48, width: 0.04, height: 0.32),
        StoreShelf("personal-care", x: 0.88, y: 0.36, width: 0.09, height: 0.10),
        StoreShelf("personal-care-2", x: 0.88, y: 0.50, width: 0.09, height: 0.10),
        StoreShelf("household-2", x: 0.88, y: 0.64, width: 0.09, height: 0.10),
        StoreShelf("bakery", x: 0.28, y: 0.84, width: 0.04, height: 0.15),
        StoreShelf("frozen-1", x: 0.36, y: 0.84, width: 0.04, height: 0.15),
        StoreShelf("frozen-2", x: 0.44, y: 0.84, width: 0.04, height: 0.15),
        StoreShelf("snacks-1", x: 0.52, y: 0.84, width: 0.04, height: 0.15),
        StoreShelf("snacks-2", x: 0.60, y: 0.84, width: 0.04, height: 0.15),
        StoreShelf("snacks-3", x: 0.68, y: 0.84, width: 0.04, height: 0.15),
        StoreShelf("wine-spirits", x: 0.84, y: 0.84, width: 0.055, height: 0.15)
    ]

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size

            ZStack(alignment: .topLeading) {
                Group {
                    ForEach(shelves) { shelf in
                        let category = category(for: shelf.id)
                        let isSelected = selectedCategory.zoneIDs.contains(shelf.id)

                        RoundedRectangle(cornerRadius: shelf.cornerRadius)
                            .fill(isSelected ? Color.primaryGreen : Color.black.opacity(0.18))
                            .frame(
                                width: shelf.width * size.width,
                                height: shelf.height * size.height
                            )
                            .position(x: shelf.x * size.width, y: shelf.y * size.height)
                            .shadow(
                                color: isSelected ? Color.primaryGreen.opacity(0.26) : .clear,
                                radius: 8,
                                x: 0,
                                y: 3
                            )
                            .onTapGesture {
                                if let category {
                                    onCategoryTap(category)
                                }
                            }
                    }
                }

                if !dynamicTypeSize.isAccessibilitySize {
                    MapTooltip(category: selectedCategory)
                        .frame(width: min(210, size.width * 0.28))
                        .position(
                            x: selectedCategory.tooltipPosition.x * size.width,
                            y: selectedCategory.tooltipPosition.y * size.height
                        )
                        .transition(.scale(scale: 0.88).combined(with: .opacity))
                        .id(selectedCategory.id)
                }
            }
            .frame(width: size.width, height: size.height)
        }
        .aspectRatio(1.75, contentMode: .fit)
        .padding(.top, 8)
    }


    private func category(for shelfID: String) -> StoreCategory? {
        StoreCategory.allCases.first { category in
            category.zoneIDs.contains(shelfID)
        }
    }
}

private struct MapTooltip: View {
    let category: StoreCategory

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "mappin.circle.fill")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.white)

            VStack(alignment: .leading, spacing: 3) {
                Text(category.rawValue)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)

                Text(category.description)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.white.opacity(0.82))
                    .lineLimit(3)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background {
            RoundedRectangle(cornerRadius: 7)
                .fill(Color.black.opacity(0.78))
        }
    }
}

#Preview {
    MapView()
}
