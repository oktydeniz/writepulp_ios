//
//  ReadingSessionTracker.swift
//  writepulp
//

import Foundation
import Observation

/// Reading session for coins: started per publication/section, pinged every 30s while the
/// reader is on screen, stopped when it goes away. The server enforces the daily cap; `dailyTotal`
/// only stops the pings once it's reached.
///
/// Without a connection the time is recorded on the device instead (OfflineReadingRecorder) and
/// paid by the backend once synced; as soon as a session can be started again, the offline
/// stretch ends and reading counts online.
@MainActor
final class ReadingSessionTracker {
    private static let interval: Duration = .seconds(30)
    private static let dailyMaxCoins = 60
    /// Backend's READING_SESSION_INACTIVE: the session was ended by one started on another device.
    private static let sessionTakenOver = 16400

    private let service: ReaderService
    private var recorder: OfflineReadingRecorder { service.offlineReading }
    /// Where the reader is in the current section (0-100), so an offline stretch starts from there.
    private var lastProgress: Double?
    private var loop: Task<Void, Never>?
    private var sessionId: String?
    private var activeKey: String?
    /// The last requested session, so it can resume after the app comes back to the foreground.
    private var requested: (publicationId: String, sectionId: String)?
    private var isPaused = false

    init(service: ReaderService) {
        self.service = service
    }

    func update(publicationId: String, sectionId: String, enabled: Bool) {
        guard enabled, service.isSignedIn else {
            requested = nil
            stop()
            return
        }
        if requested?.publicationId != publicationId || requested?.sectionId != sectionId { lastProgress = nil }
        requested = (publicationId, sectionId)
        guard !isPaused else { return }
        let key = "\(publicationId):\(sectionId)"
        if key == activeKey, loop != nil { return }
        stop()
        activeKey = key
        loop = Task { [weak self] in
            await self?.run(publicationId: publicationId, sectionId: sectionId)
        }
    }

    func pause() {
        isPaused = true
        stop()
    }

    func resume() {
        isPaused = false
        if let requested {
            update(publicationId: requested.publicationId, sectionId: requested.sectionId, enabled: true)
        }
    }

    /// Every scroll position the reader reports (0-100); counts as reading for an offline stretch.
    func onProgress(_ percent: Double) {
        lastProgress = percent
        recorder.onProgress(percent)
    }

    func stop() {
        loop?.cancel()
        loop = nil
        activeKey = nil
        recorder.close()
        if let sessionId {
            self.sessionId = nil
            let service = service
            Task { await service.stopSession(sessionId: sessionId) }
        }
    }

    private func run(publicationId: String, sectionId: String) async {
        var currentId: String?
        var anchor = Date()
        while !Task.isCancelled {
            if let id = currentId {
                let elapsed = Int(Date().timeIntervalSince(anchor))
                do {
                    let response = try await service.heartbeat(sessionId: id, sectionId: sectionId, elapsedSeconds: elapsed)
                    anchor = Date()
                    if let total = response.dailyTotal, total >= Self.dailyMaxCoins { return }
                } catch let error as APIError where error.businessCode == Self.sessionTakenOver {
                    // Reading started on another device: the last device opened is the one that
                    // earns (one session per reader), so this one stops instead of taking it back.
                    sessionId = nil
                    return
                } catch {
                    // The connection dropped or the server failed. A new session is started right
                    // away; the old one is left as is, never stopped, so its unpaid gap can't be paid
                    // on top of an offline stretch.
                    currentId = nil
                    sessionId = nil
                    continue
                }
            } else {
                do {
                    let session = try await service.startSession(publicationId: publicationId, sectionId: sectionId)
                    // Left the chapter while the session was being created.
                    if Task.isCancelled {
                        await service.stopSession(sessionId: session.sessionId)
                        return
                    }
                    // Back online: the offline stretch (if any) ends here and the server takes over.
                    recorder.close()
                    currentId = session.sessionId
                    sessionId = session.sessionId
                    anchor = Date()
                    Task { await service.syncPendingProgress() }
                    if let total = session.dailyTotal, total >= Self.dailyMaxCoins { return }
                } catch let error as APIError where error.isOffline {
                    if let userId = service.currentUserId {
                        recorder.open(userId: userId, publicationId: publicationId, sectionId: sectionId, progress: lastProgress)
                    }
                } catch {
                    // Server error or no access: nothing to record, try again on the next tick.
                }
            }
            try? await Task.sleep(for: Self.interval)
            if Task.isCancelled { return }
            recorder.tick()
        }
    }
}

/// Records reading done while offline, one stretch per section, for the backend to pay once the
/// app is back online (ReaderService.syncOfflineReading sends them). It only measures; the backend
/// decides what a stretch is worth. Time comes from the uptime clock (unaffected by changing the
/// device clock), counts only while a stretch is open (the reader is on screen), and stops
/// `idleSeconds` after the last scroll. Stretches are saved as they grow, so they survive the app
/// being killed.
@MainActor
@Observable
final class OfflineReadingRecorder {
    struct Segment: Codable {
        let id: String
        let userId: String
        let publicationId: String
        let sectionId: String
        let startedAt: Date
        /// startedAt plus the elapsed uptime, so changing the clock mid-stretch doesn't stretch it.
        let endedAt: Date
        let foregroundSeconds: Int
        /// Range scrolled during this stretch only (0-100), not the section's overall progress.
        let minProgress: Double
        let maxProgress: Double
        let interactions: Int
    }

    private struct Stretch {
        let id = UUID().uuidString
        let userId: String
        let publicationId: String
        let sectionId: String
        let startedAt = Date()
        let startedUptime: TimeInterval
        var foreground: TimeInterval = 0
        var lastTick: TimeInterval
        var lastInteraction: TimeInterval
        var minProgress: Double?
        var maxProgress: Double?
        var interactions = 0
    }

    /// Same as the backend's longest accepted gap between heartbeats.
    private static let idleSeconds: TimeInterval = 5 * 60
    /// The backend accepts stretches of up to 4 hours; split well before that.
    private static let maxStretchSeconds: TimeInterval = 3 * 60 * 60
    /// Shorter than this is a glance, not reading; not worth sending.
    private static let minStretchSeconds: TimeInterval = 10
    private static let key = "reader_offline_reading_segments"

    /// True while reading offline content that will earn coins once synced; the reader shows a note.
    private(set) var isRecording = false
    /// What the last sync paid, shown once as a toast.
    var syncMessage: String?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var open: Stretch?

    nonisolated init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    func open(userId: String, publicationId: String, sectionId: String, progress: Double?) {
        if let open, open.sectionId == sectionId, open.userId == userId { return }
        close()
        let now = self.now
        let stretch = Stretch(
            userId: userId, publicationId: publicationId, sectionId: sectionId,
            startedUptime: now, lastTick: now, lastInteraction: now,
            minProgress: progress, maxProgress: progress
        )
        open = stretch
        save(stretch)
        isRecording = true
    }

    /// A scroll or page change. Progress is 0-100.
    func onProgress(_ percent: Double) {
        guard var stretch = open else { return }
        let now = self.now
        advance(&stretch, to: now)
        if let min = stretch.minProgress, let max = stretch.maxProgress {
            if percent == min, percent == max { open = stretch; return }
            stretch.minProgress = Swift.min(min, percent)
            stretch.maxProgress = Swift.max(max, percent)
            stretch.interactions += 1
        } else {
            stretch.minProgress = percent
            stretch.maxProgress = percent
        }
        stretch.lastInteraction = now
        open = stretch
    }

    /// Called every heartbeat interval: saves the stretch so far, and splits one that runs too long.
    func tick() {
        guard var stretch = open else { return }
        let now = self.now
        advance(&stretch, to: now)
        open = stretch
        if now - stretch.startedUptime >= Self.maxStretchSeconds {
            close()
            var next = Stretch(
                userId: stretch.userId, publicationId: stretch.publicationId, sectionId: stretch.sectionId,
                startedUptime: now, lastTick: now, lastInteraction: stretch.lastInteraction,
                minProgress: stretch.maxProgress, maxProgress: stretch.maxProgress
            )
            next.interactions = 0
            open = next
            save(next)
            isRecording = true
        } else {
            save(stretch)
        }
    }

    /// Ends the open stretch (reader left, went to the background, or the connection is back).
    func close() {
        guard var stretch = open else { return }
        open = nil
        isRecording = false
        advance(&stretch, to: now)
        if stretch.foreground < Self.minStretchSeconds {
            remove(ids: [stretch.id])
        } else {
            save(stretch)
        }
    }

    /// Everything of this account except the stretch still being read, oldest first. Other
    /// accounts' stretches are dropped: they belong to whoever recorded them.
    func pending(for userId: String, limit: Int) -> [Segment] {
        let all = load()
        let mine = all.filter { $0.value.userId == userId }
        if mine.count != all.count { store(mine) }
        return mine.values
            .filter { $0.id != open?.id }
            .sorted { $0.startedAt < $1.startedAt }
            .prefix(limit)
            .map { $0 }
    }

    func remove(ids: [String]) {
        var all = load()
        ids.forEach { all[$0] = nil }
        store(all)
    }

    /// Adds the time since the last tick, up to `idleSeconds` after the last scroll.
    private func advance(_ stretch: inout Stretch, to now: TimeInterval) {
        let countUntil = Swift.min(now, stretch.lastInteraction + Self.idleSeconds)
        if countUntil > stretch.lastTick { stretch.foreground += countUntil - stretch.lastTick }
        stretch.lastTick = now
    }

    private func save(_ stretch: Stretch) {
        var all = load()
        all[stretch.id] = Segment(
            id: stretch.id,
            userId: stretch.userId,
            publicationId: stretch.publicationId,
            sectionId: stretch.sectionId,
            startedAt: stretch.startedAt,
            endedAt: stretch.startedAt.addingTimeInterval(stretch.lastTick - stretch.startedUptime),
            foregroundSeconds: Int(stretch.foreground),
            minProgress: stretch.minProgress ?? 0,
            maxProgress: stretch.maxProgress ?? 0,
            interactions: stretch.interactions
        )
        store(all)
    }

    private func load() -> [String: Segment] {
        guard let data = defaults.data(forKey: Self.key) else { return [:] }
        return (try? JSONDecoder().decode([String: Segment].self, from: data)) ?? [:]
    }

    private func store(_ segments: [String: Segment]) {
        defaults.set(try? JSONEncoder().encode(segments), forKey: Self.key)
    }
}

/// Saves how far a section was read while it is scrolled: at most every 3.5s and only after moving
/// 2%, but the last position is never dropped. It is saved once the pause is over, or by `flush`
/// when the reader leaves the section or the screen.
@MainActor
final class ReadingProgressSaver {
    private static let interval: TimeInterval = 3.5

    private let save: (_ sectionId: String, _ percent: Double) -> Void
    private var sectionId: String?
    private var savedAt = Date.distantPast
    private var savedPercent: Double = 0
    private var pending: Double?
    private var waiting: Task<Void, Never>?

    init(save: @escaping (_ sectionId: String, _ percent: Double) -> Void) {
        self.save = save
    }

    /// A section was opened with `percent` already saved for it; the previous one's last position is saved.
    func open(_ sectionId: String, percent: Double?) {
        flush()
        self.sectionId = sectionId
        savedAt = .distantPast
        savedPercent = percent ?? 0
    }

    func onProgress(_ sectionId: String, percent: Double, now: Date = Date()) {
        if sectionId != self.sectionId { open(sectionId, percent: nil) }
        // Progress never goes down, so scrolling back up doesn't replace a further position.
        let furthest = max(percent, pending ?? 0)
        let reachedEnd = furthest >= 100 && savedPercent < 100
        guard abs(furthest - savedPercent) >= 2 || reachedEnd else { return }
        pending = furthest
        let wait = Self.interval - now.timeIntervalSince(savedAt)
        if wait <= 0 {
            flush(now: now)
        } else if waiting == nil {
            waiting = Task { [weak self] in
                try? await Task.sleep(for: .seconds(wait))
                guard !Task.isCancelled else { return }
                self?.flush()
            }
        }
    }

    func flush(now: Date = Date()) {
        waiting?.cancel()
        waiting = nil
        guard let sectionId, let percent = pending else { return }
        pending = nil
        savedAt = now
        savedPercent = percent
        save(sectionId, percent)
    }
}
