//
//  RecommendationCard.swift
//  CH4-IOT-CART
//

import SwiftUI

/// One sample suggestion: the product's name and the engine's confidence, in the app's own palette. Static on
/// purpose, since tapping a suggestion has nowhere to go yet.
struct RecommendationCard: View {
    let name: String
    let confidence: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(name)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.text)
                .multilineTextAlignment(.leading)

            Text("\(Int((confidence * 100).rounded()))% match")
                .font(.caption)
                .foregroundStyle(Color.secondaryText)
        }
        .frame(width: 132, alignment: .leading)
        .padding(12)
        .background(Color.background, in: RoundedRectangle(cornerRadius: 10))
    }
}
