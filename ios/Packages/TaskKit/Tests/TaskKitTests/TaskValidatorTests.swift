import Testing

@testable import TaskKit

@Suite struct TaskValidatorTests {
    @Test func acceptsATrimmedTitleUpTo200Characters() {
        #expect(TaskValidator.issues(title: "  A  ", description: nil).isEmpty)
        #expect(TaskValidator.issues(title: String(repeating: "あ", count: 200), description: nil).isEmpty)
    }

    @Test func requiresANonBlankTitle() {
        let expected = [ValidationIssue(path: "title", message: "Title is required")]
        #expect(TaskValidator.issues(title: "   ", description: nil) == expected)
        #expect(TaskValidator.issues(title: nil, description: nil) == expected)
        #expect(TaskValidator.issues(title: nil, description: nil, titleRequired: false).isEmpty)
    }

    @Test func limitsTitleAndDescriptionLength() {
        let issues = TaskValidator.issues(
            title: String(repeating: "a", count: 201),
            description: String(repeating: "b", count: 2001))
        #expect(
            issues == [
                .init(path: "title", message: "Title must be 200 characters or fewer"),
                .init(path: "description", message: "Description must be 2000 characters or fewer"),
            ])
    }
}
