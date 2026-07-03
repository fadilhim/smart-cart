//
//  RecommendationCard.swift
//  CH4-IOT-CART
//
//  Created by kiki on 03/07/26.
//

import SwiftUI

struct RecommendationCard: View {
    let name: String
    let confidence: Double

    var body: some View {
        VStack(spacing: 5) {
            Image(systemName: "sparkles")
                .font(.title)
                .foregroundColor(.yellow)

            Text(name)
                .font(.caption)
                .fontWeight(.bold)
                .multilineTextAlignment(.center)
                .frame(width: 80)

            Text("\(Int(confidence * 100))% match")
                .font(.caption2)
                .foregroundColor(.gray)
        }
        .padding(10)
        .background(Color.purple.opacity(0.1))
        .cornerRadius(10)
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.purple.opacity(0.3), lineWidth: 1)
        )
    }
}
