import SwiftUI
import WidgetKit

/// Draws the widget again each minute for the next two hours, so "in 25 min" stays true, and at each
/// event's start and end beyond that. WidgetKit asks again once the two hours are up.
struct NextUpProvider: TimelineProvider {
    func placeholder(in context: Context) -> TodayEntry { .sample }

    func getSnapshot(in context: Context, completion: @escaping (TodayEntry) -> Void) {
        completion(context.isPreview ? .sample : TodayEntry(date: Date(), snapshot: WidgetSnapshot.load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TodayEntry>) -> Void) {
        let now = Date()
        let snapshot = WidgetSnapshot.load()
        let horizon = now.addingTimeInterval(2 * 3600)
        // Whole minutes, so the count changes as the clock does.
        let firstMinute = Date(timeIntervalSinceReferenceDate: (now.timeIntervalSinceReferenceDate / 60).rounded(.up) * 60)
        var moments: Set<Date> = [now]
        var minute = firstMinute
        while minute <= horizon {
            moments.insert(minute)
            minute.addTimeInterval(60)
        }
        for event in snapshot?.comingUp(after: now) ?? [] {
            for moment in [event.start, event.end] where moment > now && moment <= horizon { moments.insert(moment) }
        }
        let entries = moments.sorted().map { TodayEntry(date: $0, snapshot: snapshot) }
        completion(Timeline(entries: entries, policy: .after(horizon)))
    }
}

struct NextUpWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "DayfoldNextUp", provider: NextUpProvider()) { entry in
            NextUpWidgetBody(entry: entry)
                .containerBackground(.background, for: .widget)
        }
        .configurationDisplayName("Next Up")
        .description("Your next event and how long until it starts.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

private struct NextUpWidgetBody: View {
    @Environment(\.widgetFamily) private var family
    let entry: TodayEntry

    var body: some View {
        NextUpWidgetView(entry: entry, isWide: family != .systemSmall)
    }
}

struct NextUpWidgetView: View {
    let entry: TodayEntry
    let isWide: Bool

    var body: some View {
        if let snapshot = entry.snapshot {
            let events = snapshot.comingUp(after: entry.date)
            if let first = events.first {
                if isWide {
                    HStack(alignment: .top, spacing: 14) {
                        lead(first, snapshot: snapshot, then: nil)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        rest(Array(events.dropFirst().prefix(3)))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else {
                    lead(first, snapshot: snapshot, then: events.dropFirst().first)
                }
            } else {
                message("Nothing coming up", symbol: "calendar.badge.checkmark")
            }
        } else {
            message("Open Dayfold to fill this in", symbol: "calendar")
        }
    }

    private func message(_ text: String, symbol: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: symbol).font(.title2).foregroundStyle(.secondary)
            Text(text)
                .font(.caption)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
        }
    }

    private func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }

    /// "Tomorrow", or the weekday, for an event that is not today; nil when it is.
    private func dayLabel(_ date: Date) -> String? {
        let calendar = Calendar.current
        if calendar.isDate(date, inSameDayAs: entry.date) { return nil }
        if calendar.isDate(date, inSameDayAs: calendar.startOfDay(for: entry.date).addingTimeInterval(36 * 3600)) { return "Tomorrow" }
        return date.formatted(.dateTime.weekday(.wide))
    }

    /// The event that is on now, or the next one, with how long is left or still to wait.
    private func lead(_ event: WidgetSnapshot.Event, snapshot: WidgetSnapshot, then next: WidgetSnapshot.Event?) -> some View {
        let isNow = event.start <= entry.date
        let color = Color(widgetHex: event.colorHex)
        return VStack(alignment: .leading, spacing: 4) {
            Text(isNow ? "NOW" : (dayLabel(event.start)?.uppercased() ?? "NEXT UP"))
                .font(.caption2.weight(.bold))
                .foregroundStyle(isNow ? snapshot.accentColor : .secondary)
            HStack(alignment: .top, spacing: 7) {
                RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 4)
                VStack(alignment: .leading, spacing: 2) {
                    Text(event.title)
                        .font(.headline)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("\(time(event.start)) – \(time(event.end))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Text(isNow
                ? "ends \(WidgetSnapshot.countdown(to: event.end, from: entry.date))"
                : WidgetSnapshot.countdown(to: event.start, from: entry.date))
                .font(.system(.title3, design: .rounded).weight(.semibold))
                .foregroundStyle(snapshot.accentColor)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.top, 2)
            Spacer(minLength: 0)
            if let next {
                Text("Then \(time(next.start)) \(next.title)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    private func rest(_ events: [WidgetSnapshot.Event]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("LATER")
                .font(.caption2.weight(.bold))
                .foregroundStyle(.secondary)
            if events.isEmpty {
                Text("Nothing after that.").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(events) { event in
                HStack(alignment: .top, spacing: 6) {
                    RoundedRectangle(cornerRadius: 1.5).fill(Color(widgetHex: event.colorHex)).frame(width: 3, height: 28)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(event.title).font(.caption.weight(.medium)).lineLimit(1)
                        Text([dayLabel(event.start), time(event.start)].compactMap { $0 }.joined(separator: " "))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
            Spacer(minLength: 0)
        }
    }
}
