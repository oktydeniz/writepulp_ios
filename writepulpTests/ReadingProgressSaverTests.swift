//
//  ReadingProgressSaverTests.swift
//  writepulpTests
//

import XCTest
@testable import writepulp

@MainActor
final class ReadingProgressSaverTests: XCTestCase {
    private func makeSaver() -> (ReadingProgressSaver, () -> [String]) {
        let saved = Box()
        let saver = ReadingProgressSaver { saved.values.append("\($0) \(Int($1))") }
        return (saver, { saved.values })
    }

    private final class Box { var values: [String] = [] }

    func testPositionReachedDuringThePauseIsSavedOnLeaving() {
        let (saver, saved) = makeSaver()
        saver.open("a", percent: 0)
        saver.onProgress("a", percent: 30)
        saver.onProgress("a", percent: 55)
        XCTAssertEqual(saved(), ["a 30"])
        saver.flush()
        XCTAssertEqual(saved(), ["a 30", "a 55"])
    }

    func testOpeningAnotherSectionSavesThePreviousOne() {
        let (saver, saved) = makeSaver()
        saver.open("a", percent: 0)
        saver.onProgress("a", percent: 30)
        saver.onProgress("a", percent: 100)
        saver.open("b", percent: 40)
        saver.onProgress("b", percent: 41)
        saver.flush()
        XCTAssertEqual(saved(), ["a 30", "a 100"])
    }

    func testLastTwoPercentStillCountAsFinished() {
        let (saver, saved) = makeSaver()
        saver.open("a", percent: 99)
        saver.onProgress("a", percent: 100)
        XCTAssertEqual(saved(), ["a 100"])
    }
}

final class ChapterToContinueTests: XCTestCase {
    private func next(_ percents: [Double], lastRead: Int?) -> String? {
        let ids = percents.indices.map { String($0 + 1) }
        return chapterToContinue(ids, lastRead: lastRead.map(String.init)) { percents[Int($0)! - 1] }
    }

    func testStaysInAChapterThatIsNotFinished() {
        XCTAssertEqual(next([100, 40, 0], lastRead: 2), "2")
    }

    func testGoesOnToTheNextUnreadChapterAfterAFinishedOne() {
        XCTAssertEqual(next([100, 0, 0], lastRead: 1), "2")
        XCTAssertEqual(next([100, 100, 30], lastRead: 1), "3")
    }

    func testStaysAtTheEndWhenEverythingAfterItIsRead() {
        XCTAssertEqual(next([0, 100], lastRead: 2), "2")
    }

    func testNothingOpenedOrNotDownloaded() {
        XCTAssertNil(next([0, 0], lastRead: nil))
        XCTAssertNil(next([0, 0], lastRead: 9))
    }
}
