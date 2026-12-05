import SwiftUI

struct CalendarSidebarView: View {
    @Binding var selectedDate: Date
    @Binding var currentWeekStart: Date
    @ObservedObject var viewModel: WorkTrackerViewModel

    @State private var currentMonth = Date()
    private let calendar = Calendar.current
    private let weekdaySymbols = ["日", "一", "二", "三", "四", "五", "六"]

    private var monthTitle: String { DateFormatter.cnYM.string(from: currentMonth) }

    private var monthDates: [Date?] {
        guard let range = calendar.range(of: .day, in: .month, for: currentMonth),
              let first = calendar.date(from: calendar.dateComponents([.year, .month], from: currentMonth)) else { return [] }
        let leading = calendar.component(.weekday, from: first) - 1
        return Array(repeating: nil, count: leading) + range.compactMap {
            calendar.date(byAdding: .day, value: $0 - 1, to: first)
        }
    }

    private var weekRange: String {
        guard let end = calendar.date(byAdding: .day, value: 6, to: currentWeekStart) else { return "" }
        return "\(DateFormatter.md.string(from: currentWeekStart)) – \(DateFormatter.md.string(from: end))"
    }

    private var selectedDaySummary: String {
        let minutes = viewModel.dailyTotalMinutes(date: selectedDate)
        return minutes == 0 ? "尚未记录" : "已记录 \(minutes) 分钟"
    }

    private func hasData(_ date: Date) -> Bool {
        viewModel.getLog(for: date).totalMinutes > 0
    }

    private func moveMonth(_ value: Int) {
        if let date = calendar.date(byAdding: .month, value: value, to: currentMonth) {
            currentMonth = date
        }
    }

    private func moveWeek(_ value: Int) {
        if let date = calendar.date(byAdding: .weekOfYear, value: value, to: currentWeekStart) {
            currentWeekStart = date
            selectedDate = date
            currentMonth = date
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            brandHeader
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 18)

            calendarCard
                .padding(.horizontal, 12)

            weekNavigator
                .padding(.horizontal, 12)
                .padding(.top, 12)

            Spacer(minLength: 16)

            userCard
                .padding(12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppTheme.sidebar)
        .onAppear { currentMonth = selectedDate }
    }

    private var brandHeader: some View {
        HStack(spacing: 11) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(AppTheme.accent.gradient)
                Image(systemName: "calendar.badge.clock")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: 36, height: 36)

            VStack(alignment: .leading, spacing: 2) {
                Text("WorkTracker")
                    .font(.system(size: 15, weight: .semibold))
                Text("日程与服务工作台")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
    }

    private var calendarCard: some View {
        VStack(spacing: 12) {
            HStack {
                Button { moveMonth(-1) } label: {
                    Image(systemName: "chevron.left")
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)

                Spacer()
                Button(monthTitle) {
                    currentMonth = Date()
                    selectedDate = Date()
                }
                .font(.system(size: 13, weight: .semibold))
                .buttonStyle(.plain)
                .help("回到今天")
                Spacer()

                Button { moveMonth(1) } label: {
                    Image(systemName: "chevron.right")
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
            }

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: 7), spacing: 5) {
                ForEach(weekdaySymbols, id: \.self) { symbol in
                    Text(symbol)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.tertiary)
                        .frame(height: 18)
                }

                ForEach(Array(monthDates.enumerated()), id: \.offset) { _, date in
                    if let date {
                        dayButton(date)
                    } else {
                        Color.clear.frame(height: 29)
                    }
                }
            }
        }
        .surfaceCard(padding: 12, radius: 14)
    }

    private func dayButton(_ date: Date) -> some View {
        let isSelected = calendar.isDate(date, inSameDayAs: selectedDate)
        let isToday = calendar.isDateInToday(date)
        let day = calendar.component(.day, from: date)

        return Button {
            selectedDate = date
        } label: {
            ZStack(alignment: .bottom) {
                Circle()
                    .fill(isSelected ? AppTheme.accent : (isToday ? AppTheme.accent.opacity(0.13) : .clear))
                    .frame(width: 27, height: 27)
                Text("\(day)")
                    .font(.system(size: 11, weight: isSelected || isToday ? .semibold : .regular))
                    .foregroundStyle(isSelected ? Color.white : Color.primary)
                    .frame(width: 27, height: 27)
                if hasData(date) {
                    Circle()
                        .fill(isSelected ? Color.white : AppTheme.positive)
                        .frame(width: 3.5, height: 3.5)
                        .offset(y: -2)
                }
            }
            .frame(height: 29)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var weekNavigator: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("工作周")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            HStack(spacing: 8) {
                Button { moveWeek(-1) } label: {
                    Image(systemName: "chevron.left")
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(.plain)

                VStack(spacing: 2) {
                    Text(weekRange)
                        .font(.system(size: 12, weight: .semibold))
                    Text(selectedDaySummary)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)

                Button { moveWeek(1) } label: {
                    Image(systemName: "chevron.right")
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(.plain)
            }
            .padding(8)
            .background(AppTheme.cardInset, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
    }

    private var userCard: some View {
        HStack(spacing: 10) {
            CachedUserAvatarView(
                user: viewModel.currentUser,
                revision: viewModel.avatarRevision,
                size: 30
            )

            VStack(alignment: .leading, spacing: 1) {
                Text(viewModel.currentUser?.userName ?? "未登录")
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                Text(viewModel.currentUser?.storeName ?? "连接账号后同步数据")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Circle()
                .fill(viewModel.isLoggedIn() ? AppTheme.positive : Color.secondary.opacity(0.4))
                .frame(width: 7, height: 7)
        }
        .padding(10)
        .background(AppTheme.card.opacity(0.72), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

#Preview {
    CalendarSidebarView(
        selectedDate: .constant(Date()),
        currentWeekStart: .constant(Date()),
        viewModel: WorkTrackerViewModel()
    )
    .frame(width: 260, height: 720)
}
