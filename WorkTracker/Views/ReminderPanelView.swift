import SwiftUI

// MARK: - 周提醒面板

struct ReminderPanelView: View {
    @Binding var isPresented: Bool
    @ObservedObject var viewModel: WorkTrackerViewModel

    @State private var reminders: [ReminderItem] = []
    @State private var newReminderTitle = ""
    @State private var selectedWeekStart: Date
    @State private var editingItemId: String?
    @State private var editingTitle = ""
    @FocusState private var addFieldFocused: Bool

    private let calendar = Calendar.current

    init(isPresented: Binding<Bool>, viewModel: WorkTrackerViewModel, initialTitle: String = "") {
        _isPresented = isPresented
        _viewModel = ObservedObject(wrappedValue: viewModel)
        _newReminderTitle = State(initialValue: initialTitle)
        let cal = Calendar.current
        var comps = cal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: Date())
        comps.weekday = 1
        _selectedWeekStart = State(initialValue: cal.date(from: comps) ?? Date())
    }

    private var currentWeekStartString: String { DateFormatter.ymd.string(from: selectedWeekStart) }
    private var weeklyReminders: [ReminderItem] { reminders.filter { $0.weekStartDate == currentWeekStartString } }
    private var incompleteReminders: [ReminderItem] { weeklyReminders.filter { !$0.isCompleted } }
    private var completedReminders: [ReminderItem] { weeklyReminders.filter(\.isCompleted) }
    private var completionFraction: Double {
        guard !weeklyReminders.isEmpty else { return 0 }
        return Double(completedReminders.count) / Double(weeklyReminders.count)
    }
    private var isCurrentWeek: Bool { calendar.isDate(selectedWeekStart, equalTo: Date(), toGranularity: .weekOfYear) }

    var body: some View {
        VStack(spacing: 0) {
            AppPanelHeader(
                title: "提醒",
                subtitle: "按工作周整理待办，保持节奏清晰",
                systemName: "checklist.checked",
                color: AppTheme.warning
            ) {
                Button {
                    isPresented = false
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            }

            ScrollView {
                VStack(spacing: 16) {
                    weekOverview
                    composer

                    if weeklyReminders.isEmpty {
                        AppEmptyStateView(
                            title: "本周还没有提醒",
                            message: "添加一件最重要的事，让本周从清晰开始。",
                            systemName: "sparkles",
                            color: AppTheme.warning
                        )
                        .frame(minHeight: 230)
                        .surfaceCard(padding: 0)
                    } else {
                        if !incompleteReminders.isEmpty {
                            reminderSection(title: "待完成", subtitle: "\(incompleteReminders.count) 项需要处理", items: incompleteReminders, color: AppTheme.warning)
                        }
                        if !completedReminders.isEmpty {
                            reminderSection(title: "已完成", subtitle: "\(completedReminders.count) 项已收尾", items: completedReminders, color: AppTheme.positive)
                        }
                    }
                }
                .padding(20)
            }
            .scrollContentBackground(.hidden)
        }
        .frame(width: 660, height: 650)
        .background(AppTheme.canvas)
        .onAppear(perform: loadReminders)
    }

    private var weekOverview: some View {
        VStack(spacing: 14) {
            HStack {
                Button(action: previousWeek) {
                    Image(systemName: "chevron.left").frame(width: 20, height: 20)
                }
                .buttonStyle(.bordered)

                VStack(spacing: 3) {
                    Text(isCurrentWeek ? "本周" : "工作周")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.accent)
                    Text(weekRangeString())
                        .font(.headline)
                }
                .frame(maxWidth: .infinity)

                Button(action: nextWeek) {
                    Image(systemName: "chevron.right").frame(width: 20, height: 20)
                }
                .buttonStyle(.bordered)
                .disabled(isCurrentWeek)
            }

            HStack(spacing: 14) {
                ZStack {
                    Circle().stroke(AppTheme.cardInset, lineWidth: 7)
                    Circle()
                        .trim(from: 0, to: completionFraction)
                        .stroke(AppTheme.positive, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text("\(Int(completionFraction * 100))%")
                        .font(.caption.bold().monospacedDigit())
                }
                .frame(width: 58, height: 58)

                VStack(alignment: .leading, spacing: 4) {
                    Text(weeklyReminders.isEmpty ? "可以开始规划了" : "已完成 \(completedReminders.count) / \(weeklyReminders.count)")
                        .font(.headline)
                    Text(incompleteReminders.isEmpty && !weeklyReminders.isEmpty ? "本周事项已全部完成" : "完成一项，节奏就更清晰一点")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
        }
        .surfaceCard(padding: 16)
    }

    private var composer: some View {
        HStack(spacing: 10) {
            Image(systemName: "plus.circle.fill")
                .font(.title3)
                .foregroundStyle(AppTheme.warning)
            TextField("添加本周提醒…", text: $newReminderTitle)
                .textFieldStyle(.plain)
                .focused($addFieldFocused)
                .onSubmit(addReminder)
            Button("添加", action: addReminder)
                .buttonStyle(.borderedProminent)
                .tint(AppTheme.warning)
                .disabled(newReminderTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(14)
        .background(AppTheme.card, in: RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous)
                .stroke(addFieldFocused ? AppTheme.warning.opacity(0.55) : AppTheme.separator, lineWidth: 1)
        }
    }

    private func reminderSection(title: String, subtitle: String, items: [ReminderItem], color: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.bottom, 4)

            ForEach(items) { item in
                reminderRow(item, color: color)
            }
        }
        .surfaceCard(padding: 15)
    }

    private func reminderRow(_ item: ReminderItem, color: Color) -> some View {
        HStack(spacing: 12) {
            Button { toggleReminder(item) } label: {
                Image(systemName: item.isCompleted ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(item.isCompleted ? AppTheme.positive : color.opacity(0.75))
            }
            .buttonStyle(.plain)

            if editingItemId == item.id {
                TextField("提醒内容", text: $editingTitle)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(finishEditing)
                Button(action: finishEditing) { Image(systemName: "checkmark") }
                    .buttonStyle(.borderless)
                Button(action: cancelEditing) { Image(systemName: "xmark") }
                    .buttonStyle(.borderless)
            } else {
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title)
                        .font(.body)
                        .foregroundStyle(item.isCompleted ? .secondary : .primary)
                        .strikethrough(item.isCompleted)
                    Text(item.isCompleted ? "已完成" : "本周待办")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                Spacer()
                Menu {
                    Button("编辑", systemImage: "pencil") { startEditing(item) }
                    Divider()
                    Button("删除", systemImage: "trash", role: .destructive) { deleteReminder(item) }
                } label: {
                    Image(systemName: "ellipsis")
                        .frame(width: 26, height: 24)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(AppTheme.cardInset.opacity(item.isCompleted ? 0.45 : 0.8), in: RoundedRectangle(cornerRadius: AppTheme.insetRadius, style: .continuous))
    }

    private func weekRangeString() -> String {
        guard let end = calendar.date(byAdding: .day, value: 6, to: selectedWeekStart) else { return "" }
        return "\(DateFormatter.cnMD.string(from: selectedWeekStart)) – \(DateFormatter.cnMD.string(from: end))"
    }

    private func previousWeek() {
        if let value = calendar.date(byAdding: .weekOfYear, value: -1, to: selectedWeekStart) { selectedWeekStart = value }
    }

    private func nextWeek() {
        if let value = calendar.date(byAdding: .weekOfYear, value: 1, to: selectedWeekStart), value <= Date() { selectedWeekStart = value }
    }

    private func getRemindersFileURL() -> URL {
        viewModel.getDocumentsDirectory().appendingPathComponent("reminders.json")
    }

    private func loadReminders() {
        if let data = try? Data(contentsOf: getRemindersFileURL()),
           let loaded = try? JSONDecoder().decode([ReminderItem].self, from: data) {
            reminders = loaded
        }
    }

    private func saveReminders() {
        if let data = try? JSONEncoder().encode(reminders) { try? data.write(to: getRemindersFileURL()) }
        viewModel.refreshIncompleteReminderCount(for: selectedWeekStart)
    }

    private func addReminder() {
        let title = newReminderTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        reminders.append(ReminderItem(title: title, weekStartDate: currentWeekStartString))
        newReminderTitle = ""
        saveReminders()
    }

    private func toggleReminder(_ item: ReminderItem) {
        guard let index = reminders.firstIndex(where: { $0.id == item.id }) else { return }
        reminders[index].isCompleted.toggle()
        reminders[index].completedAt = reminders[index].isCompleted ? DateFormatter.ymdHms.string(from: Date()) : nil
        saveReminders()
    }

    private func startEditing(_ item: ReminderItem) {
        editingItemId = item.id
        editingTitle = item.title
    }

    private func finishEditing() {
        guard let id = editingItemId, let index = reminders.firstIndex(where: { $0.id == id }) else { return }
        let title = editingTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if title.isEmpty { reminders.remove(at: index) } else { reminders[index].title = title }
        editingItemId = nil
        saveReminders()
    }

    private func cancelEditing() { editingItemId = nil }
    private func deleteReminder(_ item: ReminderItem) {
        reminders.removeAll { $0.id == item.id }
        saveReminders()
    }
}

#Preview {
    ReminderPanelView(isPresented: .constant(true), viewModel: WorkTrackerViewModel())
}
