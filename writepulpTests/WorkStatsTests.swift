//
//  WorkStatsTests.swift
//  writepulpTests
//

import XCTest
@testable import writepulp

final class WorkStatsTests: XCTestCase {
    private func depth(readers: Int, _ buckets: [Int]) -> SectionReadDepth {
        SectionReadDepth(sectionId: "s", title: "Chapter", order: 1, readers: readers, buckets: buckets)
    }

    func testShareFallsByTheReadersWhoStoppedBeforeEachPoint() {
        XCTAssertEqual(depth(readers: 4, [1, 0, 2, 1]).reached, [1, 0.75, 0.75, 0.25])
    }

    func testChapterNobodyReadHasNoShare() {
        XCTAssertEqual(depth(readers: 0, [0, 0]).reached, [0, 0])
    }

    func testAgeLabels() {
        XCTAssertEqual(["UNDER_18", "18_24", "55_PLUS"].map(ReaderDemographics.ageLabel), ["<18", "18-24", "55+"])
    }
}
