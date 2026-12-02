import SwiftUI
import TaskKit

/// Create / edit form, shown as a sheet. The status picker appears only when editing.
struct TaskFormView: View {
    @State private var model: TaskFormModel
    private let onSaved: (TaskItem) -> Void
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focusedField: Field?

    private enum Field { case title, description }

    init(model: TaskFormModel, onSaved: @escaping (TaskItem) -> Void = { _ in }) {
        _model = State(initialValue: model)
        self.onSaved = onSaved
    }

    var body: some View {
        NavigationStack {
            Form {
                if let formError = model.formError {
                    Section {
                        Label(formError, systemImage: "exclamationmark.circle")
                            .foregroundStyle(.red)
                            .accessibilityIdentifier("form_error")
                    }
                }

                Section {
                    TextField("e.g. Prepare project proposal", text: $model.title)
                        .focused($focusedField, equals: .title)
                        .submitLabel(.next)
                        .onSubmit { focusedField = .description }
                        .accessibilityIdentifier("task_title")
                } header: {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(model.subtitle)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Text("Task name \(Text("*").foregroundStyle(.red))")
                    }
                    .textCase(nil)
                } footer: {
                    fieldError("title")
                }

                Section {
                    TextField(
                        "Add a few details to help you get started...", text: $model.description,
                        axis: .vertical
                    )
                    .lineLimit(5...10)
                    .focused($focusedField, equals: .description)
                    .accessibilityIdentifier("task_description")
                } header: {
                    Text("Description \(Text("Optional").foregroundStyle(.secondary).font(.caption2))")
                        .textCase(nil)
                } footer: {
                    fieldError("description")
                }

                if model.isEditing {
                    Section {
                        Picker("Status", selection: $model.status) {
                            ForEach(TaskStatus.allCases) { status in
                                Text(status.label).tag(status)
                            }
                        }
                        .accessibilityIdentifier("task_status")
                    } footer: {
                        fieldError("status")
                    }
                }

                Section {
                } footer: {
                    Text("\(Text("*").foregroundStyle(.red)) Required field")
                }
            }
            .navigationTitle(model.navigationTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(model.isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(model.isSaving ? "Saving…" : model.submitLabel, action: submit)
                    .disabled(model.isSaving)
                }
            }
            .interactiveDismissDisabled(model.isSaving)
            .onAppear {
                if !model.isEditing { focusedField = .title }
            }
        }
    }

    private func submit() {
        // The multi-line description field passes its latest edits to the
        // binding asynchronously, so a quick tap on Save could read stale text.
        // End editing first and let the pending update land before submitting.
        focusedField = nil
        UIApplication.shared.sendAction(
            #selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        Task {
            await Task.yield()
            if let task = await model.submit() {
                dismiss()
                onSaved(task)
            } else if model.fieldErrors["title"] != nil {
                focusedField = .title
            }
        }
    }

    @ViewBuilder private func fieldError(_ field: String) -> some View {
        if let message = model.fieldErrors[field] {
            Text(message)
                .foregroundStyle(.red)
                .accessibilityIdentifier("task_\(field)_error")
        }
    }
}

#Preview("Create") {
    TaskFormView(model: TaskFormModel(mode: .create, store: TaskStore(api: InMemoryTaskAPI())))
}

#Preview("Edit") {
    TaskFormView(model: TaskFormModel(
        mode: .edit(TaskItem(title: "Prepare project proposal", description: "Outline")),
        store: TaskStore(api: InMemoryTaskAPI())))
}
