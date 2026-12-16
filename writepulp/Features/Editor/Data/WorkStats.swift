//
//  WorkStats.swift
//  writepulp
//

import Foundation

/// The part of backend's PublicationStatsResponse the app shows. Optionals: an older server.
struct WorkStats: Decodable {
    let totalReaders: Int
    /// 0-100
    let averageProgress: Double
    let ratingTotalAverage: Double
    let ratingTotalCount: Int
    let libraryTotalCount: Int
    /// 0-1
    let completionRate: Double?
    /// 0-1
    let interactionRate: Double?
    let totalImpressionCount: Int?
    let totalFeedClickCount: Int?
    let totalReactionCount: Int?
    let totalCommentCount: Int?
    let readDepth: [SectionReadDepth]?
    let readerDemographics: ReaderDemographics?
}

/// How far the readers of a chapter got: buckets[i] readers stopped between i*10% and (i+1)*10%.
struct SectionReadDepth: Decodable, Identifiable {
    let sectionId: String
    let title: String?
    let order: Int
    let readers: Int
    let buckets: [Int]

    var id: String { sectionId }

    /// Share of readers (0-1) who got to each tenth of the chapter.
    var reached: [Double] {
        var left = readers
        return buckets.map { stopped in
            defer { left -= stopped }
            return readers > 0 ? Double(left) / Double(readers) : 0
        }
    }
}

struct ReaderDemographics: Decodable {
    /// Backend's key for readers who didn't share it.
    static let undisclosed = "UNDISCLOSED"

    let countries: [String: Int]?
    let ageGroups: [String: Int]?

    /// "18_24" -> "18-24", "55_PLUS" -> "55+", "UNDER_18" -> "<18".
    static func ageLabel(_ key: String) -> String {
        if key.hasPrefix("UNDER_") { return "<" + key.dropFirst("UNDER_".count) }
        if key.hasSuffix("_PLUS") { return key.dropLast("_PLUS".count) + "+" }
        return key.replacingOccurrences(of: "_", with: "-")
    }
}
