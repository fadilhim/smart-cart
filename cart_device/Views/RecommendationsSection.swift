//
//  Untitled.swift
//  CH4-IOT-CART
//
//  Created by kiki on 03/07/26.
//

import SwiftUI

struct RecommendationsSection: View {
    let recommendations: [(name: String, aiLabel: String, confidence: Double)]

    var body: some View {
        if !recommendations.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("✨ Recommended for you")
                    .font(.headline)
                    .foregroundColor(.purple)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(recommendations, id: \.aiLabel) { rec in
                            RecommendationCard(name: rec.name, confidence: rec.confidence)
                        }
                    }
                    .padding(.vertical, 5)
                }
            }
            .padding(.horizontal)
        }
    }
}
