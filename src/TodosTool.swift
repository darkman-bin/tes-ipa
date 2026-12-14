import SwiftUI
import UserNotifications

// MARK: - Todos tool

struct TodoTask: Identifiable, Codable {
    let id: UUID
    var title: String
    var done: Bool
    var createdAt: Date
}

final class TodoStore: ObservableObject {
    @Published var tasks: [TodoTask] = []

    private static let key = "todo_tasks"

    init() {
        if let data = Prefs.string(TodoStore.key, "").data(using: .utf8),
           let saved = try? JSONDecoder().decode([TodoTask].self, from: data) {
            tasks = saved
        }
    }

    func save() {
        guard let data = try? JSONEncoder().encode(tasks) else { return }
        UserDefaults.standard.set(String(data: data, encoding: .utf8), forKey: TodoStore.key)
    }

    func add(_ title: String) {
        let clean = title.trimmed
        guard !clean.isEmpty else { return }
        tasks.insert(TodoTask(id: UUID(), title: clean, done: false, createdAt: Date()), at: 0)
        save()
    }

    func toggle(_ task: TodoTask) {
        if let index = tasks.firstIndex(where: { $0.id == task.id }) {
            tasks[index].done.toggle()
        }
        save()
    }

    func remove(_ task: TodoTask) {
        tasks.removeAll { $0.id == task.id }
        save()
    }

    func clearDone() {
        tasks.removeAll { $0.done }
        save()
    }

    var remaining: Int {
        return tasks.filter { !$0.done }.count
    }

    var doneCount: Int {
        return tasks.filter { $0.done }.count
    }
}

struct TodosTool: View {
    @StateObject private var store = TodoStore()
    @State private var newTitle = ""
    @State private var showDone = true

    private var visibleTasks: [TodoTask] {
        return showDone ? store.tasks : store.tasks.filter { !$0.done }
    }

    var body: some View {
        ToolPage(title: T("المهام", "Todos")) {
            addCard
            summaryCard
            if store.tasks.isEmpty {
                EmptyState(icon: "checklist",
                           title: T("ما فيه مهام", "No tasks"),
                           text: T("أضف أول مهمة من الحقل فوق", "Add your first task above"))
                    .glass(24)
            } else {
                listCard
            }
        }
    }

    private var addCard: some View {
        HStack(spacing: 10) {
            TextField(T("مهمة جديدة...", "New task..."), text: $newTitle)
                .submitLabel(.done)
                .onSubmit(addTask)
            Button {
                addTask()
            } label: {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 26))
                    .foregroundStyle(Color.accentColor)
            }
            .buttonStyle(PressStyle())
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .glass(20)
    }

    private var summaryCard: some View {
        HStack {
            Label(String(store.remaining) + T(" متبقية", " remaining"), systemImage: "circle")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
            Spacer()
            Label(String(store.doneCount) + T(" منجزة", " done"), systemImage: "checkmark.circle.fill")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color.green)
        }
        .panel()
    }

    private var listCard: some View {
        VStack(spacing: 0) {
            ForEach(visibleTasks) { task in
                row(task)
                if task.id != visibleTasks.last?.id {
                    Divider().opacity(0.4)
                }
            }
            if store.doneCount > 0 {
                Divider().opacity(0.4)
                Button {
                    store.clearDone()
                    Haptics.tap()
                } label: {
                    Label(T("حذف المنجزة", "Clear done"), systemImage: "trash")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Color.red)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .glass(24)
    }

    private func row(_ task: TodoTask) -> some View {
        HStack(spacing: 12) {
            Button {
                store.toggle(task)
                Haptics.select()
            } label: {
                Image(systemName: task.done ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22))
                    .foregroundStyle(task.done ? Color.green : Color.secondary)
            }
            .buttonStyle(PressStyle())
            Text(task.title)
                .font(.body.weight(task.done ? .regular : .medium))
                .strikethrough(task.done)
                .foregroundStyle(task.done ? Color.secondary : Color.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                store.remove(task)
                Haptics.tap()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(PressStyle())
        }
        .padding(.vertical, 12)
        .contentShape(Rectangle())
    }

    private func addTask() {
        store.add(newTitle)
        newTitle = ""
        if !store.tasks.isEmpty { Haptics.success() }
        hideKeyboard()
    }
}
