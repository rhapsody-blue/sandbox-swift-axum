import SwiftUI
import TaskKit

/// The status pill, colored like the web sandboxes (gray / orange / green).
struct StatusBadge: View {
    let status: TaskStatus

    var body: some View {
        Text(status.label)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .foregroundStyle(color)
            .background(color.opacity(0.14), in: Capsule())
            .accessibilityLabel("Status: \(status.label)")
    }

    private var color: Color {
        switch status {
        case .todo: .secondary
        case .inProgress: .orange
        case .done: .green
        }
    }
}

#Preview {
    VStack(spacing: 8) {
        ForEach(TaskStatus.allCases) { StatusBadge(status: $0) }
    }
}
