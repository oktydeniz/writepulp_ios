//
//  CreateWorkViewModel.swift
//  writepulp
//

import UIKit
import Observation
import SwiftUI

/// Limits of a work's description and tags; the backend (PublicationLimits.kt), web and Android use the same.
enum WorkTags {
    static let summaryLimit = 2000
    static let limit = 15
    static let lengthLimit = 30

    /// Comma-separated input as tags: trimmed, blanks dropped, repeats removed regardless of case.
    static func parse(_ raw: String) -> [String] {
        var seen = Set<String>()
        return raw.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }

    /// Why the tags cannot be saved, or nil.
    static func problem(_ tags: [String]) -> LocalizedStringKey? {
        if tags.count > limit { return "editor_work_tags_too_many \(limit)" }
        if tags.contains(where: { $0.count > lengthLimit }) { return "editor_work_tag_too_long \(lengthLimit)" }
        return nil
    }
}

/// Under the tags field: how many there are, or what is wrong with them.
struct WorkTagsNote: View {
    let raw: String

    var body: some View {
        let tags = WorkTags.parse(raw)
        if let problem = WorkTags.problem(tags) {
            Text(problem).font(.caption).foregroundStyle(.red)
        } else {
            Text("editor_work_tag_count \(tags.count) \(WorkTags.limit)")
                .font(.caption).foregroundStyle(AppColors.onSurfaceVariant)
        }
    }
}

@MainActor
@Observable
final class CreateWorkViewModel {
    static let titleLimit = 120
    static let summaryLimit = WorkTags.summaryLimit
    static let categoryLimit = 5

    var type: PublicationType
    var title = ""
    var summary = ""
    var language: String
    var categoryIds: Set<String> = []
    var ageCategory: AgeCategory = .allAges
    var copyright: WorkCopyright = .allRightsReserved
    /// Comma separated, as on the web.
    var tags = ""
    var isSupportedWithAI = false
    var isFree = true
    var cover: UIImage?

    private(set) var categoryGroups: [CategoryGroup] = []
    private(set) var isLoadingCategories = false
    private(set) var isSaving = false
    var toastMessage: String?

    private let service: EditorService

    init(type: PublicationType, service: EditorService) {
        self.type = type
        self.service = service
        let appLanguage = AppPreferences.currentLanguageCode
        language = ContentLanguage.codes.contains(appLanguage) ? appLanguage : "en"
    }

    var trimmedTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
    var trimmedSummary: String { summary.trimmingCharacters(in: .whitespacesAndNewlines) }

    var canSubmit: Bool {
        !trimmedTitle.isEmpty && !trimmedSummary.isEmpty && !categoryIds.isEmpty && !isSaving
            && WorkTags.problem(WorkTags.parse(tags)) == nil
    }

    /// Names of the picked categories, in the order the picker lists them.
    var selectedCategoryNames: [String] {
        categoryGroups.flatMap(\.subCategories).filter { categoryIds.contains($0.id ?? "") }.map(\.name)
    }

    func loadCategories() async {
        guard categoryGroups.isEmpty else { return }
        isLoadingCategories = true
        defer { isLoadingCategories = false }
        categoryGroups = (try? await service.categories()) ?? []
    }

    func toggleCategory(_ id: String) {
        if categoryIds.contains(id) {
            categoryIds.remove(id)
        } else if categoryIds.count < Self.categoryLimit {
            categoryIds.insert(id)
        }
    }

    /// Returns the new work's id.
    func submit() async -> String? {
        guard canSubmit else { return nil }
        isSaving = true
        defer { isSaving = false }
        do {
            var coverPath: String?
            if let jpeg = cover?.compressedJPEG() {
                coverPath = try await service.uploadImage(jpeg, type: .cover)
            }
            let request = WorkCreateRequest(
                title: trimmedTitle,
                type: type,
                language: language,
                categoryIds: Array(categoryIds),
                summary: trimmedSummary,
                coverImg: coverPath,
                ageCategory: ageCategory,
                copyright: copyright,
                tags: WorkTags.parse(tags),
                isSupportedWithAI: isSupportedWithAI,
                isFree: isFree
            )
            return try await service.createWork(request)
        } catch APIError.cancelled {
            return nil
        } catch {
            toastMessage = error.localizedDescription
            return nil
        }
    }
}
