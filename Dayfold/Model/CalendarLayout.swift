import Foundation

/// Side-by-side placement for overlapping blocks in a day column.
enum CalendarLayout {
    struct Span: Identifiable, Equatable {
        let id: String
        let start: Date
        let end: Date
    }

    struct Placed: Identifiable, Equatable {
        let id: String
        let start: Date
        let end: Date
        /// Zero-based column within its group of overlapping spans.
        var column: Int
        /// How many columns that group needs.
        var columns: Int
    }

    static func place(_ spans: [Span]) -> [Placed] {
        let sorted = spans.sorted {
            $0.start != $1.start ? $0.start < $1.start : $0.end > $1.end
        }
        var result: [Placed] = []
        var groupStart = 0
        var groupEnd = Date.distantPast
        var columnEnds: [Date] = []

        func closeGroup() {
            for index in groupStart..<result.count { result[index].columns = max(1, columnEnds.count) }
            groupStart = result.count
            columnEnds = []
        }

        for span in sorted {
            if span.start >= groupEnd, groupStart < result.count { closeGroup() }
            let column = columnEnds.firstIndex { $0 <= span.start } ?? columnEnds.count
            if column == columnEnds.count { columnEnds.append(span.end) } else { columnEnds[column] = span.end }
            result.append(Placed(id: span.id, start: span.start, end: span.end, column: column, columns: 1))
            groupEnd = max(groupEnd, span.end)
        }
        closeGroup()
        return result
    }
}

/// Buckets tasks the way the Tasks screen shows them.
enum TaskGrouping {
    struct Group: Identifiable, Equatable {
        enum Kind: String { case overdue, today, week, later, undated, completed }
        let kind: Kind
        let tasks: [PlannerTask]

        var id: String { kind.rawValue }
        var title: String {
            switch kind {
            case .overdue: "Overdue"
            case .today: "Today"
            case .week: "Next 7 Days"
            case .later: "Later"
            case .undated: "No Date"
            case .completed: "Completed"
            }
        }
    }

    static func sorted(_ tasks: [PlannerTask]) -> [PlannerTask] {
        tasks.sorted { a, b in
            if a.isDone != b.isDone { return !a.isDone }
            let aDue = a.due ?? .distantFuture, bDue = b.due ?? .distantFuture
            if aDue != bDue { return aDue < bDue }
            if a.priority != b.priority { return a.priority > b.priority }
            return a.title.localizedCaseInsensitiveCompare(b.title) == .orderedAscending
        }
    }

    static func groups(_ tasks: [PlannerTask], now: Date = Date()) -> [Group] {
        let today = now.startOfDay
        let tomorrow = today.addingDays(1)
        let weekEnd = today.addingDays(8)
        let open = tasks.filter { !$0.isDone }

        let buckets: [(Group.Kind, [PlannerTask])] = [
            (.overdue, open.filter { ($0.due ?? .distantFuture) < today }),
            (.today, open.filter { $0.due.map { $0 >= today && $0 < tomorrow } ?? false }),
            (.week, open.filter { $0.due.map { $0 >= tomorrow && $0 < weekEnd } ?? false }),
            (.later, open.filter { $0.due.map { $0 >= weekEnd } ?? false }),
            (.undated, open.filter { $0.due == nil }),
            (.completed, tasks.filter(\.isDone).sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }),
        ]
        return buckets.compactMap { kind, items in
            guard !items.isEmpty else { return nil }
            return Group(kind: kind, tasks: kind == .completed ? items : sorted(items))
        }
    }
}
