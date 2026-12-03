//
//  RecommendationsSection.swift
//  CH4-IOT-CART
//

import SwiftUI

/// The sample recommendation strip shown with the cart list. The label says what the strip is: demo output,
/// not a trained model. Nothing in it is tappable, because there is no destination behind a card yet.
struct RecommendationsSection: View {
    let recommendations: [Recommendation]

    var body: some View {
        if !recommendations.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Sample recommendations, demo data")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.text)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(recommendations) { recommendation in
                            RecommendationCard(
                                name: recommendation.displayName,
                                confidence: recommendation.confidence
                            )
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 40)
            .padding(.top, 20)
        }
    }
}
