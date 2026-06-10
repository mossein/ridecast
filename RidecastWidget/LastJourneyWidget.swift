import SwiftUI
import WidgetKit

// Twilight violet — matches Theme.accent / the Live Activity.
private let widgetAmber = Color(red: 0.545, green: 0.486, blue: 0.965)
private let widgetNight = Color(red: 0.043, green: 0.051, blue: 0.078)

// MARK: - Timeline

struct LastJourneyEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
}

struct LastJourneyProvider: TimelineProvider {
    func placeholder(in context: Context) -> LastJourneyEntry {
        LastJourneyEntry(date: Date(), snapshot: .empty)
    }

    func getSnapshot(in context: Context, completion: @escaping (LastJourneyEntry) -> Void) {
        completion(LastJourneyEntry(date: Date(), snapshot: readSnapshot()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<LastJourneyEntry>) -> Void) {
        // The app reloads timelines whenever it saves, so a single never-expiring entry is enough.
        let entry = LastJourneyEntry(date: Date(), snapshot: readSnapshot())
        completion(Timeline(entries: [entry], policy: .never))
    }

    private func readSnapshot() -> WidgetSnapshot {
        guard let url = WidgetSnapshot.fileURL,
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
        else { return .empty }
        return decoded
    }
}

// MARK: - Widget

struct LastJourneyWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "LastJourneyWidget", provider: LastJourneyProvider()) { entry in
            LastJourneyView(snapshot: entry.snapshot)
                .containerBackground(widgetNight, for: .widget)
        }
        .configurationDisplayName("Your rides")
        .description("Blocks lit and your last night out.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

// MARK: - View

private struct LastJourneyView: View {
    @Environment(\.widgetFamily) private var family
    let snapshot: WidgetSnapshot

    var body: some View {
        if snapshot.journeyCount == 0 {
            emptyState
        } else if family == .systemMedium {
            medium
        } else {
            small
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 8) {
            WidgetRipple()
                .frame(width: 30, height: 30)
            Spacer(minLength: 0)
            Text("No rides yet —\nthe city's waiting.")
                .font(.system(size: 14, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.45))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .fontDesign(.rounded)
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 0) {
            WidgetRipple()
                .frame(width: 26, height: 26)
            Spacer(minLength: 0)
            Text("\(snapshot.litBlocks)")
                .font(.system(size: 38, weight: .bold, design: .rounded))
                .foregroundStyle(widgetAmber)
                .contentTransition(.numericText())
            Text("blocks lit")
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.6))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private var medium: some View {
        HStack(spacing: 18) {
            VStack(alignment: .leading, spacing: 0) {
                WidgetRipple()
                    .frame(width: 26, height: 26)
                Spacer(minLength: 0)
                Text("\(snapshot.litBlocks)")
                    .font(.system(size: 36, weight: .bold, design: .rounded))
                    .foregroundStyle(widgetAmber)
                Text("blocks lit")
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.6))
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Rectangle().fill(.white.opacity(0.1)).frame(width: 1)

            VStack(alignment: .leading, spacing: 4) {
                Text("LAST RIDE")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(widgetAmber.opacity(0.85))
                Text(snapshot.lastJourneyTitle ?? "A ride")
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                Spacer(minLength: 0)
                Text(detailLine)
                    .font(.system(size: 12, design: .rounded))
                    .foregroundStyle(.white.opacity(0.55))
                if let date = snapshot.lastJourneyDate {
                    Text(date, style: .relative)
                        .font(.system(size: 11, design: .rounded))
                        .foregroundStyle(.white.opacity(0.4))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var detailLine: String {
        let dist = snapshot.lastDistanceM < 1000
            ? "\(Int(snapshot.lastDistanceM)) m"
            : String(format: "%.1f km", snapshot.lastDistanceM / 1000)
        return "\(dist) · \(snapshot.lastStoryCount) stories"
    }
}

// MARK: - Ripple mark (echoes the app icon / Live Activity glyph)

private struct WidgetRipple: View {
    var body: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.35), lineWidth: 2).scaleEffect(0.95)
            Circle().stroke(.white.opacity(0.6), lineWidth: 2).scaleEffect(0.6)
            Circle().fill(widgetAmber).frame(width: 7, height: 7)
                .shadow(color: widgetAmber.opacity(0.5), radius: 3)
        }
    }
}
