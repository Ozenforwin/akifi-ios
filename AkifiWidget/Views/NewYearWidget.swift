import SwiftUI
import WidgetKit

/// «Новый год» (2026-12-06): the days until New Year with Аки in a Santa
/// hat. Needs no data — the date is all it reads — so it works signed out
/// too; the medium size adds quick entry for the holiday shopping.
struct NewYearWidget: Widget {
    let kind = AkifiWidgetKind.newYear

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: NewYearProvider()) { entry in
            NewYearWidgetEntryView(entry: entry)
        }
        .configurationDisplayName(
            Text(LocalizedStringResource("widget.newYear.displayName", defaultValue: "Новый год"))
        )
        .description(
            Text(LocalizedStringResource(
                "widget.newYear.description",
                defaultValue: "Сколько дней до праздника — и Аки в новогодней шапке"
            ))
        )
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular, .accessoryInline])
        .contentMarginsDisabled()
    }
}

struct NewYearEntry: TimelineEntry {
    let date: Date
}

/// An entry now and at each of the next midnights: the count changes
/// while the app is closed.
struct NewYearProvider: TimelineProvider {
    func placeholder(in context: Context) -> NewYearEntry {
        NewYearEntry(date: Date())
    }

    func getSnapshot(in context: Context, completion: @escaping (NewYearEntry) -> Void) {
        completion(NewYearEntry(date: Date()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<NewYearEntry>) -> Void) {
        let now = Date()
        let entries = [NewYearEntry(date: now)] + AkiNewYear.midnights(after: now, count: 7).map(NewYearEntry.init)
        completion(Timeline(entries: entries, policy: .atEnd))
    }
}

private struct NewYearWidgetEntryView: View {
    let entry: NewYearEntry

    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        let card = AkiNewYear.card(on: entry.date)
        Group {
            switch family {
            case .systemSmall:
                AkiNewYearSmallView(card: card, renderingMode: renderingMode)
            case .systemMedium:
                AkiNewYearMediumView(card: card, renderingMode: renderingMode)
            default:
                AkiNewYearAccessoryView(card: card, family: family)
            }
        }
        .widgetURL(URL(string: "akifi://home"))
        .containerBackground(for: .widget) {
            AkiWinterBackground(driftWidth: family == .systemMedium ? AkiNewYearMediumView.driftWidth : 1)
        }
    }
}
