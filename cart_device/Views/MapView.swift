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

private struct StoreMarker: Identifiable {
    let id = UUID()
    let x: CGFloat
    let y: CGFloat
}

struct MapView: View {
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
                            Text("What are you looking for?")
                                .font(.system(size: 26, weight: .bold))
                                .foregroundStyle(Color.primaryGreen)

                            Text("Tap on a category or aisle to see products")
                                .font(.system(size: 12, weight: .medium))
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
                    .frame(width: 360, alignment: .topLeading)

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
            .font(.system(size: 13, weight: .bold))

            Spacer()

            Button {} label: {
                Image(systemName: "xmark")
                    .font(.system(size: 17, weight: .medium))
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
    let category: StoreCategory
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Circle()
                    .fill(isSelected ? .white : Color.primaryGreen)
                    .frame(width: 8, height: 8)

                Text(category.rawValue)
                    .font(.system(size: 13, weight: .semibold))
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
    let selectedCategory: StoreCategory
    let onCategoryTap: (StoreCategory) -> Void

    private let shelves: [StoreShelf] = [
        StoreShelf("meat-top", x: 0.38, y: 0.11, width: 0.045, height: 0.12),
        StoreShelf("dairy-top", x: 0.45, y: 0.11, width: 0.045, height: 0.12),
        StoreShelf("dairy-right", x: 0.52, y: 0.11, width: 0.045, height: 0.12),
        StoreShelf("grocery-1", x: 0.59, y: 0.11, width: 0.045, height: 0.12),
        StoreShelf("grocery-2", x: 0.68, y: 0.10, width: 0.038, height: 0.15),
        StoreShelf("pet-aisle", x: 0.80, y: 0.11, width: 0.045, height: 0.12),
        StoreShelf("household", x: 0.88, y: 0.10, width: 0.038, height: 0.15),
        StoreShelf("produce-left", x: 0.31, y: 0.33, width: 0.065, height: 0.21),
        StoreShelf("produce-front", x: 0.31, y: 0.55, width: 0.065, height: 0.21),
        StoreShelf("baby-aisle", x: 0.39, y: 0.40, width: 0.035, height: 0.39),
        StoreShelf("grocery-side-1", x: 0.46, y: 0.40, width: 0.035, height: 0.39),
        StoreShelf("grocery-side-2", x: 0.53, y: 0.40, width: 0.035, height: 0.39),
        StoreShelf("beverages-1", x: 0.60, y: 0.40, width: 0.035, height: 0.39),
        StoreShelf("beverages-2", x: 0.67, y: 0.40, width: 0.035, height: 0.39),
        StoreShelf("pharmacy", x: 0.78, y: 0.39, width: 0.035, height: 0.40),
        StoreShelf("personal-care", x: 0.90, y: 0.30, width: 0.075, height: 0.10),
        StoreShelf("personal-care-2", x: 0.90, y: 0.43, width: 0.075, height: 0.10),
        StoreShelf("household-2", x: 0.90, y: 0.56, width: 0.075, height: 0.10),
        StoreShelf("bakery", x: 0.28, y: 0.76, width: 0.035, height: 0.38),
        StoreShelf("frozen-1", x: 0.37, y: 0.76, width: 0.035, height: 0.38),
        StoreShelf("frozen-2", x: 0.45, y: 0.76, width: 0.035, height: 0.38),
        StoreShelf("snacks-1", x: 0.53, y: 0.76, width: 0.035, height: 0.38),
        StoreShelf("snacks-2", x: 0.61, y: 0.76, width: 0.035, height: 0.38),
        StoreShelf("snacks-3", x: 0.69, y: 0.76, width: 0.035, height: 0.38),
        StoreShelf("wine-spirits", x: 0.83, y: 0.76, width: 0.055, height: 0.26)
    ]

    private let markers: [StoreMarker] = [
        StoreMarker(x: 0.18, y: 0.81),
        StoreMarker(x: 0.36, y: 0.51),
        StoreMarker(x: 0.46, y: 0.51),
        StoreMarker(x: 0.54, y: 0.51),
        StoreMarker(x: 0.62, y: 0.51),
        StoreMarker(x: 0.70, y: 0.51),
        StoreMarker(x: 0.77, y: 0.51),
        StoreMarker(x: 0.89, y: 0.35),
        StoreMarker(x: 0.35, y: 0.93),
        StoreMarker(x: 0.48, y: 0.93),
        StoreMarker(x: 0.61, y: 0.93),
        StoreMarker(x: 0.73, y: 0.93),
        StoreMarker(x: 0.90, y: 0.73)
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

                miniShelves(in: size)

                checkoutBlock(title: "Cart\nStation", width: size.width * 0.075, height: size.height * 0.15)
                    .position(x: size.width * 0.18, y: size.height * 0.71)

                checkoutBlock(title: "Cashier", width: size.width * 0.14, height: size.height * 0.055)
                    .position(x: size.width * 0.31, y: size.height * 0.99)

                checkoutBlock(title: "Self Checkout", width: size.width * 0.26, height: size.height * 0.055)
                    .position(x: size.width * 0.62, y: size.height * 0.99)

                ForEach(markers) { marker in
                    Circle()
                        .fill(Color.primaryGreen)
                        .frame(width: 11, height: 11)
                        .overlay {
                            Circle().stroke(.white, lineWidth: 2)
                        }
                        .position(x: marker.x * size.width, y: marker.y * size.height)
                }

                VStack(spacing: 4) {
                    Image(systemName: "figure.walk")
                        .font(.system(size: 16, weight: .bold))
                    Text("Entrance")
                        .font(.system(size: 10, weight: .bold))
                }
                .foregroundStyle(Color.primaryGreen)
                .position(x: size.width * 0.17, y: size.height * 0.985)

                MapTooltip(category: selectedCategory)
                    .frame(width: min(210, size.width * 0.28))
                    .position(
                        x: selectedCategory.tooltipPosition.x * size.width,
                        y: selectedCategory.tooltipPosition.y * size.height
                    )
                    .transition(.scale(scale: 0.88).combined(with: .opacity))
                    .id(selectedCategory.id)
            }
            .frame(width: size.width, height: size.height)
        }
        .aspectRatio(1.75, contentMode: .fit)
        .padding(.top, 8)
    }

    @ViewBuilder
    private func miniShelves(in size: CGSize) -> some View {
        let smallShelves = [
            StoreShelf("mini-a", x: 0.18, y: 0.49, width: 0.035, height: 0.05),
            StoreShelf("mini-b", x: 0.23, y: 0.49, width: 0.035, height: 0.05),
            StoreShelf("mini-c", x: 0.18, y: 0.56, width: 0.035, height: 0.05),
            StoreShelf("mini-d", x: 0.23, y: 0.56, width: 0.035, height: 0.05),
            StoreShelf("mini-e", x: 0.89, y: 0.62, width: 0.035, height: 0.04),
            StoreShelf("mini-f", x: 0.94, y: 0.62, width: 0.035, height: 0.04),
            StoreShelf("mini-g", x: 0.89, y: 0.68, width: 0.035, height: 0.04),
            StoreShelf("mini-h", x: 0.94, y: 0.68, width: 0.035, height: 0.04)
        ]

        ForEach(smallShelves) { shelf in
            RoundedRectangle(cornerRadius: 2)
                .fill(Color.black.opacity(0.16))
                .frame(width: shelf.width * size.width, height: shelf.height * size.height)
                .position(x: shelf.x * size.width, y: shelf.y * size.height)
        }
    }

    private func checkoutBlock(title: String, width: CGFloat, height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 2)
            .fill(Color.black.opacity(0.14))
            .frame(width: width, height: height)
            .overlay {
                Text(title)
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(.black.opacity(0.36))
                    .multilineTextAlignment(.center)
            }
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
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(.white)

            VStack(alignment: .leading, spacing: 3) {
                Text(category.rawValue)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)

                Text(category.description)
                    .font(.system(size: 9.5, weight: .medium))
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
