import Foundation

/// Client-side validation with the API's rules and messages
/// (`api/src/tasks/validation.rs`), so most errors show before a request.
public enum TaskValidator {
    public static let titleMaxLength = 200
    public static let descriptionMaxLength = 2000

    /// - Parameters:
    ///   - title: `nil` means "not sent" (allowed only when `titleRequired` is false).
    ///   - description: `nil` means "no description".
    public static func issues(
        title: String?,
        description: String?,
        titleRequired: Bool = true
    ) -> [ValidationIssue] {
        var issues: [ValidationIssue] = []
        if let title {
            let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                issues.append(.init(path: "title", message: "Title is required"))
            } else if trimmed.unicodeScalars.count > titleMaxLength {
                // The API counts characters as PostgreSQL does (code points).
                issues.append(
                    .init(
                        path: "title", message: "Title must be \(titleMaxLength) characters or fewer"))
            }
        } else if titleRequired {
            issues.append(.init(path: "title", message: "Title is required"))
        }
        if let description, description.unicodeScalars.count > descriptionMaxLength {
            issues.append(
                .init(
                    path: "description",
                    message: "Description must be \(descriptionMaxLength) characters or fewer"))
        }
        return issues
    }
}
