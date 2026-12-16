//
//  RecommendationsView.swift
//  writepulp
//

import SwiftUI

/// "Similar", "readers also read" and "followers also follow"; empty lists are left out.
@MainActor
struct RecommendationsView: View {
    let related: RelatedPublications
    var titleColor = AppColors.onBackground
    let onOpen: (MainRoute) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            works("content_detail_similar_publications", key: "similar", related.similarPublications)
            works("content_detail_also_read", key: "also_read", related.otherReads)
            if !related.alsoFollowedAuthors.isEmpty {
                row("content_detail_also_followed") {
                    ForEach(related.alsoFollowedAuthors) { author in
                        Button { onOpen(.profile(userId: author.uuid)) } label: {
                            AuthorCard(author: author.card, nameColor: titleColor)
                        }
                        .buttonStyle(PressableButtonStyle())
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func works(_ title: LocalizedStringKey, key: String, _ items: [SimilarPublication]) -> some View {
        if !items.isEmpty {
            row(title) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    PublicationLink(
                        id: item.uuid,
                        place: CardPlace(surface: .detail, section: key, position: index),
                        onOpen: onOpen
                    ) {
                        PublicationCard(content: item.cardContent, coverHeight: 140).frame(width: 160)
                    }
                }
            }
        }
    }

    private func row<Content: View>(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(titleColor)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12, content: content)
                    .padding(.vertical, 4)
                    .padding(.horizontal, 1)
            }
        }
    }
}
