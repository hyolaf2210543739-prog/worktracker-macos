import SwiftUI

struct WeeklyScheduleView: View {
    @ObservedObject var viewModel: WorkTrackerViewModel
    @Binding var currentWeekStart: Date
    
    private let hours = Array(9...22)
    private let weekdays = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
    
    private func getEvents(for date: Date) -> [ScheduleEvent] {
        return viewModel.scheduleEvents.filter {
            $0.occurs(on: date) &&
            $0.type != .work && 
            $0.type != .free && 
            !$0.title.contains("休息")
        }
    }
    
    private func workDay(for date: Date) -> WorkDay? {
        return viewModel.workDays.first { $0.occurs(on: date) }
    }

    private func isDayFree(_ date: Date) -> Bool {
        workDay(for: date)?.isFree ?? false
    }

    private func getWorkTime(for date: Date) -> String? {
        workDay(for: date)?.workTime
    }
    
    private let timeAxisHeight: CGFloat = 390
    private let hoursPerDay = 13 // 9:00 - 22:00
    
    private func getEventPosition(_ event: ScheduleEvent) -> (top: CGFloat, height: CGFloat) {
        let totalMinutes = hoursPerDay * 60
        let startMinutes = (event.startHour - 9) * 60 + event.startMinute
        let top = (CGFloat(startMinutes) / CGFloat(totalMinutes)) * timeAxisHeight
        let height = (CGFloat(event.durationMinutes) / CGFloat(totalMinutes)) * timeAxisHeight
        return (max(0, top), max(22, height))
    }
    
    private func getWeekDayDates() -> [Date] {
        var dates: [Date] = []
        for i in 0..<7 {
            if let date = Calendar.current.date(byAdding: .day, value: i, to: currentWeekStart) {
                dates.append(date)
            }
        }
        return dates
    }
    
    private func formatDayDate(_ date: Date) -> String {
        DateFormatter.dayOnly.string(from: date)
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                HStack(alignment: .center, spacing: 8) {
                    Image(systemName: "calendar")
                        .foregroundColor(.blue)
                    Text("本周日程")
                        .font(.headline)
                }
                
                Spacer()
                
                HStack(spacing: 8) {
                    Button(action: {
                        currentWeekStart = Calendar.current.date(byAdding: .weekOfYear, value: -1, to: currentWeekStart)!
                        Task {
                            await viewModel.syncSchedule(withWeekStart: currentWeekStart)
                        }
                    }) {
                        Image(systemName: "chevron.left")
                            .font(.title)
                    }
                    .buttonStyle(.plain)
                    
                    Text(formatWeekRange())
                        .font(.body)
                        .fontWeight(.medium)
                    
                    Button(action: {
                        currentWeekStart = Calendar.current.date(byAdding: .weekOfYear, value: 1, to: currentWeekStart)!
                        Task {
                            await viewModel.syncSchedule(withWeekStart: currentWeekStart)
                        }
                    }) {
                        Image(systemName: "chevron.right")
                            .font(.title)
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            
            if viewModel.scheduleEvents.isEmpty && viewModel.workDays.isEmpty {
                VStack(spacing: 8) {
                    Text("暂无日程数据")
                        .font(.body)
                        .foregroundColor(.secondary)
                    Text("点击同步数据获取本周日程安排")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                .padding(32)
                .frame(maxWidth: .infinity)
                .background(AppTheme.card)
                .cornerRadius(AppTheme.cardRadius)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("本周工作时间")
                            .font(.subheadline)
                            .fontWeight(.medium)
                        
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 12) {
                            ForEach(1...7, id: \.self) { dayIndex in
                                let date = getWeekDayDates()[dayIndex - 1]
                                let isFree = isDayFree(date)
                                let workTime = getWorkTime(for: date)
                                
                                VStack(spacing: 4) {
                                    Text(weekdays[dayIndex - 1])
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                    
                                    if isFree {
                                        Text("休息")
                                            .font(.body)
                                            .fontWeight(.medium)
                                            .foregroundColor(.red)
                                    } else if let time = workTime {
                                        Text(time)
                                            .font(.body)
                                            .fontWeight(.medium)
                                            .foregroundColor(.green)
                                    } else {
                                        Text("待定")
                                            .font(.body)
                                            .foregroundColor(.secondary)
                                    }
                                }
                                .padding(8)
                                .frame(maxWidth: .infinity)
                                .background(isFree ? Color.red.opacity(0.08) : AppTheme.card)
                                .cornerRadius(AppTheme.insetRadius)
                                .shadow(color: .black.opacity(0.04), radius: 4, x: 0, y: 1)
                            }
                        }
                    }
                    .padding(12)
                    .background(AppTheme.card)
                    .cornerRadius(AppTheme.cardRadius)
                    .shadow(color: AppTheme.cardShadow, radius: 8, x: 0, y: 2)
                    
                    HStack(spacing: 0) {
                        VStack(spacing: 0) {
                            Text("时间")
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .frame(height: 40)
                                .background(AppTheme.card)
                            
                            ForEach(hours, id: \.self) { hour in
                                Text("\(hour):00")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                    .frame(height: timeAxisHeight / CGFloat(hoursPerDay))
                                    .background(AppTheme.card)
                            }
                        }
                        .frame(width: 50)
                        
                        ForEach(1...7, id: \.self) { dayIndex in
                            let date = getWeekDayDates()[dayIndex - 1]
                            VStack(spacing: 0) {
                                VStack(spacing: 4) {
                                    Text(weekdays[dayIndex - 1])
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                    Text(formatDayDate(date))
                                        .font(.body)
                                        .fontWeight(.medium)
                                }
                                .frame(height: 40)
                                .background(AppTheme.card)
                                
                                ZStack(alignment: .topLeading) {
                                    if isDayFree(date) {
                                        Rectangle()
                                            .fill(Color.red.opacity(0.15))
                                    } else {
                                        Color.clear
                                    }
                                    
                                    ForEach(getEvents(for: date)) { event in
                                        let position = getEventPosition(event)
                                        ScheduleEventView(event: event)
                                            .frame(maxWidth: .infinity)
                                            .frame(height: position.height)
                                            .offset(y: position.top)
                                    }
                                }
                                .frame(height: timeAxisHeight)
                            }
                            .border(edge: .trailing, color: dayIndex == 7 ? Color.clear : Color(.separatorColor))
                            .frame(maxWidth: .infinity)
                        }
                    }
                    .background(AppTheme.card)
                    .cornerRadius(AppTheme.cardRadius)
                    .shadow(color: AppTheme.cardShadow, radius: 8, x: 0, y: 2)
                    .padding(.bottom, 8)
                    
                    HStack(spacing: 16) {
                        ForEach(ScheduleEventType.allCases, id: \.rawValue) { type in
                            if type != .free {
                                HStack(spacing: 4) {
                                    Rectangle()
                                        .fill(type.color)
                                        .frame(width: 12, height: 12)
                                        .cornerRadius(2)
                                    Text(type.rawValue)
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
    
    private func formatWeekRange() -> String {
        let weekEnd = Calendar.current.date(byAdding: .day, value: 6, to: currentWeekStart)!
        return "\(DateFormatter.cnMD.string(from: currentWeekStart)) - \(DateFormatter.cnMD.string(from: weekEnd))"
    }
}

struct ScheduleEventView: View {
    let event: ScheduleEvent
    
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(event.title)
                .font(.caption)
                .foregroundColor(.white)
                .fontWeight(.medium)
                .lineLimit(1)
            Text(event.timeDescription)
                .font(.caption2)
                .foregroundColor(.white.opacity(0.8))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(4)
        .background(event.type.color.opacity(0.9))
        .cornerRadius(6)
    }
}

extension ScheduleEventType {
    static var allCases: [ScheduleEventType] {
        return [.publicClass, .privateClass, .quickStart, .storeSupport, .onlineConsult, .inStoreConsult, .leave, .work]
    }
}

#Preview {
    WeeklyScheduleView(viewModel: WorkTrackerViewModel(), currentWeekStart: .constant(Date()))
        .padding()
}
