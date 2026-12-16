//
//  HomeView.swift
//  writepulp
//

import SwiftUI

@MainActor
struct HomeView: View {
    let onOpen: (MainRoute) -> Void
    let onSignIn: () -> Void

    @Environment(SessionStore.self) private var session
    @State private var model: HomeViewModel

    init(
        service: HomeService,
        preferences: AppPreferences,
        onOpen: @escaping (MainRoute) -> Void,
        onSignIn: @escaping () -> Void
    ) {
        self.onOpen = onOpen
        self.onSignIn = onSignIn
        _model = State(initialValue: HomeViewModel(service: service, preferences: preferences))
    }

    var body: some View {
        Group {
            if let feed = model.feed {
                content(feed)
            } else if let error = model.errorMessage {
                errorState(error)
            } else {
                HomeSkeleton()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppColors.background.ignoresSafeArea())
        .overlay(alignment: .bottomTrailing) {
            if session.canWrite {
                FloatingCreateButton(options: PublicationType.writable, onPick: { onOpen(.editor(.createWork(type: $0))) })
            }
        }
        .task { await model.loadIfNeeded() }
    }

    private func content(_ feed: HomeFeed) -> some View {
        let isSignedIn = session.isLoggedIn
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 24) {
                HomeGreetingHeader(
                    userName: session.fullName,
                    showsGuestGreeting: !isSignedIn || feed.mode == .limited
                )

                if feed.mode == .limited {
                    LimitedModeBanner(onSignIn: onSignIn)
                }

                if isSignedIn, model.showsInspiration {
                    InspirationBoxCard(index: model.inspirationIndex(signupDay: session.isLoggedIn ? session.signupDay : nil)) {
                        withAnimation { model.dismissInspiration() }
                    }
                    .padding(.horizontal, 16)
                }

                if isSignedIn, !feed.continueReading.isEmpty {
                    HomeSectionBlock(title: String(localized: "home_continue_reading")) {
                        publicationCards(feed.continueReading, section: "continue_reading")
                    }
                }

                ForEach(feed.sections.filter { !$0.items.isEmpty }) { section in
                    HomeSectionBlock(title: section.displayTitle) {
                        onOpen(.homeSection(key: section.key, title: section.displayTitle, type: feed.typeFilter))
                    } content: {
                        publicationCards(section.items, section: section.key)
                    }
                }

                if !feed.authorsOfTheWeek.isEmpty {
                    HomeSectionBlock(title: String(localized: "home_authors_of_week")) {
                        onOpen(.authorsOfTheWeek)
                    } content: {
                        ForEach(feed.authorsOfTheWeek) { author in
                            Button { onOpen(.profile(userId: author.id)) } label: { AuthorCard(author: author) }
                                .buttonStyle(PressableButtonStyle())
                        }
                    }
                }

                if !model.communities.isEmpty {
                    HomeSectionBlock(title: String(localized: "home_popular_communities")) {
                        ForEach(model.communities) { community in
                            Button {
                                onOpen(.community(id: community.uuid, name: community.name))
                            } label: {
                                CommunityCard(community: community)
                            }
                            .buttonStyle(PressableButtonStyle())
                        }
                    }
                }
            }
            .padding(.vertical, 16)
        }
        .refreshable { await model.load() }
    }

    private func publicationCards(_ cards: [PublicationFeedCard], section: String) -> some View {
        ForEach(Array(cards.enumerated()), id: \.element.id) { index, card in
            PublicationLink(id: card.id, place: CardPlace(surface: .home, section: section, position: index), onOpen: onOpen) {
                PublicationCard(content: card.cardContent).frame(width: 180)
            }
        }
    }

    private func errorState(_ message: String) -> some View {
        VStack(spacing: 12) {
            Text(message)
                .font(.system(size: 15))
                .foregroundStyle(AppColors.error)
                .multilineTextAlignment(.center)
            TextLinkButton(title: "retry", color: AppColors.primary) {
                Task { await model.load() }
            }
        }
        .padding(24)
    }
}

/// Placeholder rows while the first feed loads.
private struct HomeSkeleton: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                ForEach(0..<3, id: \.self) { _ in
                    VStack(alignment: .leading, spacing: 12) {
                        SkeletonBlock(width: 140, height: 18).padding(.horizontal, 16)
                        // Wider than the screen, like the real carousels; kept leading instead of centered.
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 12) {
                                ForEach(0..<3, id: \.self) { _ in
                                    PublicationCardSkeleton().frame(width: 180)
                                }
                            }
                            .padding(.horizontal, 16)
                        }
                        .scrollDisabled(true)
                    }
                }
            }
            .padding(.vertical, 20)
            .shimmering()
        }
        .scrollDisabled(true)
        .accessibilityHidden(true)
    }
}
