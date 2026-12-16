//
//  WorkStatsView.swift
//  writepulp
//

import SwiftUI

/// How one work is read: the key numbers of the web's author dashboard.
@MainActor
struct WorkStatsView: View {
    let workId: String
    let service: EditorService

    @State private var stats: WorkStats?
    @State private var errorMessage: String?

    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        Group {
            if let stats {
                content(stats)
            } else if let errorMessage {
                ErrorStateView(message: errorMessage) { Task { await load() } }
                    .frame(maxHeight: .infinity)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(AppColors.background.ignoresSafeArea())
        .navigationTitle("work_stats_title")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func load() async {
        do {
            stats = try await service.workStats(id: workId)
            errorMessage = nil
        } catch APIError.cancelled {
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func content(_ stats: WorkStats) -> some View {
        let shown = stats.totalImpressionCount ?? 0
        let opened = stats.totalFeedClickCount ?? 0
        return ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                LazyVGrid(columns: columns, spacing: 12) {
                    metric("work_stats_impressions", shown.formatted())
                    metric(
                        "work_stats_feed_clicks",
                        shown > 0 ? "\(opened.formatted()) (\(percent(Double(opened) / Double(shown))))" : opened.formatted()
                    )
                    metric("work_stats_readers", stats.totalReaders.formatted())
                    metric("work_stats_completion", percent(stats.completionRate ?? 0))
                    metric("work_stats_avg_read", percent(stats.averageProgress / 100))
                    metric("work_stats_interaction", percent(stats.interactionRate ?? 0))
                    metric("work_stats_reactions", (stats.totalReactionCount ?? 0).formatted())
                    metric("work_stats_comments", (stats.totalCommentCount ?? 0).formatted())
                    metric("work_stats_library", stats.libraryTotalCount.formatted())
                    metric(
                        "work_stats_rating",
                        stats.ratingTotalCount > 0 ? stats.ratingTotalAverage.formatted(.number.precision(.fractionLength(1))) : "-"
                    )
                }

                depth((stats.readDepth ?? []).filter { $0.readers > 0 }.sorted { $0.order < $1.order })

                bars("work_stats_countries", stats.readerDemographics?.countries) {
                    Locale.current.localizedString(forRegionCode: $0) ?? $0
                }
                bars("work_stats_ages", stats.readerDemographics?.ageGroups, name: ReaderDemographics.ageLabel)

                note("work_stats_updated_daily")
            }
            .padding(16)
        }
        .refreshable { await load() }
    }

    private func metric(_ label: LocalizedStringKey, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: value)
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(AppColors.onSurface)
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(AppColors.onSurfaceVariant)
                .lineLimit(2, reservesSpace: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(AppColors.surface, in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }

    private func title(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(.system(size: 17, weight: .bold))
            .foregroundStyle(AppColors.onBackground)
    }

    private func note(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(AppColors.onSurfaceVariant)
    }

    /// Ten cells from the start to the end of each chapter; the paler, the fewer readers got there.
    private func depth(_ sections: [SectionReadDepth]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                title("work_stats_depth")
                note("work_stats_depth_hint")
            }
            if sections.isEmpty { note("work_stats_no_data") }
            ForEach(sections) { section in
                let reached = section.reached
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Text(verbatim: section.title ?? "")
                            .font(.system(size: 14))
                            .foregroundStyle(AppColors.onBackground)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        Text("work_stats_depth_end".localized(percent(reached.last ?? 0)))
                            .font(.system(size: 12))
                            .foregroundStyle(AppColors.onSurfaceVariant)
                            .fixedSize()
                    }
                    HStack(spacing: 2) {
                        ForEach(Array(reached.enumerated()), id: \.offset) { _, share in
                            RoundedRectangle(cornerRadius: 3)
                                .fill(AppColors.primary.opacity(share))
                                .background(AppColors.surface, in: RoundedRectangle(cornerRadius: 3))
                                .frame(height: 18)
                        }
                    }
                    .accessibilityHidden(true)
                }
            }
        }
    }

    @ViewBuilder
    private func bars(_ heading: LocalizedStringKey, _ values: [String: Int]?, name: @escaping (String) -> String) -> some View {
        let top = (values ?? [:]).filter { $0.value > 0 }.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(6)
        if let most = top.first?.value {
            VStack(alignment: .leading, spacing: 10) {
                title(heading)
                ForEach(top, id: \.key) { key, readers in
                    HStack(spacing: 10) {
                        Text(verbatim: key == ReaderDemographics.undisclosed ? String(localized: "work_stats_undisclosed") : name(key))
                            .lineLimit(1)
                            .frame(width: 110, alignment: .leading)
                        ProgressView(value: Double(readers), total: Double(most))
                            .tint(AppColors.primary)
                        Text(verbatim: readers.formatted())
                    }
                    .font(.system(size: 14))
                    .foregroundStyle(AppColors.onBackground)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    /// `share`: 0-1
    private func percent(_ share: Double) -> String {
        share.formatted(.percent.precision(.fractionLength(0)))
    }
}
