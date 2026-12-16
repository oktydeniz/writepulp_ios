//
//  ReaderEventTracker.swift
//  writepulp
//

import SwiftUI

/// Mirrors backend's ReaderEventSurface (features/events/ReaderEventDtos.kt).
enum ReaderEventSurface: String, Encodable {
    case home = "HOME"
    case homeSection = "HOME_SECTION"
    case search = "SEARCH"
    case detail = "DETAIL"
    case profile = "PROFILE"
    case library = "LIBRARY"

    /// Backend's TrafficSource for reading that starts here.
    var trafficSource: String {
        switch self {
        case .home, .homeSection: "HOME_FEED"
        case .search: "SEARCH"
        case .profile: "PROFILE"
        case .library: "LIBRARY"
        case .detail: "OTHER"
        }
    }
}

/// Where a card is shown. `section` is the home section or list key, `position` its 0-based place.
struct CardPlace: Equatable {
    let surface: ReaderEventSurface
    var section: String?
    var position: Int?
}

struct ReaderEvent: Encodable {
    enum Kind: String, Encodable {
        case impression = "IMPRESSION"
        case click = "CLICK"
    }

    let type: Kind
    let publicationId: String
    let surface: ReaderEventSurface
    let section: String?
    let position: Int?
}

private struct ReaderEventsRequest: Encodable {
    let platform = "IOS"
    let events: [ReaderEvent]
}

/// Tells the server which works were shown and opened, for recommendations and the author's numbers.
/// Sent in batches; a batch that can't be sent is dropped, these counts don't need to be exact.
@MainActor
final class ReaderEventTracker {
    static let shared = ReaderEventTracker()

    private static let flushDelay = Duration.seconds(5)
    private static let maxBatch = 50

    private var api: APIClient?
    private var queue: [ReaderEvent] = []
    private var seen: Set<String> = []
    private var pendingFlush: Task<Void, Never>?
    private var lastClick: (publicationId: String, surface: ReaderEventSurface)?

    private init() {}

    func configure(api: APIClient) {
        self.api = api
    }

    func shown(_ publicationId: String, at place: CardPlace) {
        guard seen.insert("\(publicationId)|\(place.surface.rawValue)|\(place.section ?? "")").inserted else { return }
        enqueue(.impression, publicationId, place)
    }

    func clicked(_ publicationId: String, at place: CardPlace) {
        lastClick = (publicationId, place.surface)
        enqueue(.click, publicationId, place)
        if place.surface == .search, let api {
            Task {
                _ = try? await api.send(Endpoint<EmptyResponse>(
                    path: "search/click",
                    method: .post,
                    query: [URLQueryItem(name: "publicationId", value: publicationId)]
                ))
            }
        }
    }

    /// Where the reader came to this work from, if it was opened from a list.
    func trafficSource(of publicationId: String) -> String? {
        lastClick?.publicationId == publicationId ? lastClick?.surface.trafficSource : nil
    }

    /// Also called when the app goes to the background.
    func flush() {
        pendingFlush?.cancel()
        pendingFlush = nil
        guard let api, !queue.isEmpty else { return }
        let events = queue
        queue = []
        Task {
            _ = try? await api.send(Endpoint<EmptyResponse>(
                path: "events",
                method: .post,
                body: ReaderEventsRequest(events: events)
            ))
        }
    }

    private func enqueue(_ type: ReaderEvent.Kind, _ publicationId: String, _ place: CardPlace) {
        queue.append(ReaderEvent(
            type: type,
            publicationId: publicationId,
            surface: place.surface,
            section: place.section,
            position: place.position
        ))
        if queue.count >= Self.maxBatch {
            flush()
        } else if pendingFlush == nil {
            pendingFlush = Task {
                try? await Task.sleep(for: Self.flushDelay)
                if !Task.isCancelled { flush() }
            }
        }
    }
}

/// A card that opens a work and reports being seen and tapped.
@MainActor
struct PublicationLink<Label: View>: View {
    let id: String
    let place: CardPlace
    let onOpen: (MainRoute) -> Void
    @ViewBuilder let label: Label

    var body: some View {
        Button {
            ReaderEventTracker.shared.clicked(id, at: place)
            onOpen(.publication(id: id))
        } label: {
            label
        }
        .buttonStyle(PressableButtonStyle())
        .trackShown(id, at: place)
    }
}

extension View {
    /// Reports the card once it is really seen: half of it on screen for a second.
    func trackShown(_ publicationId: String, at place: CardPlace) -> some View {
        modifier(CardSeenModifier(publicationId: publicationId, place: place))
    }
}

private struct CardSeenModifier: ViewModifier {
    let publicationId: String
    let place: CardPlace

    @State private var isVisible = false

    func body(content: Content) -> some View {
        let screen = UIScreen.main.bounds
        content
            .onGeometryChange(for: Bool.self) { proxy in
                let frame = proxy.frame(in: .global)
                let visible = frame.intersection(screen)
                guard !visible.isNull, frame.width > 0, frame.height > 0 else { return false }
                return visible.width * visible.height >= frame.width * frame.height / 2
            } action: { isVisible = $0 }
            .onDisappear { isVisible = false }
            .task(id: isVisible) {
                guard isVisible else { return }
                try? await Task.sleep(for: .seconds(1))
                if !Task.isCancelled { ReaderEventTracker.shared.shown(publicationId, at: place) }
            }
    }
}
