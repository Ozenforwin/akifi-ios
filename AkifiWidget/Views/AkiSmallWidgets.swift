import SwiftUI
import WidgetKit

// The small Аки widgets (1.6.1, design «Small — лимит, стрик, баланс») and
// their Lock Screen forms. The kinds are the ones users already placed —
// «Баланс», «Лимит на сегодня», «Стрик», «Итог дня» keep their place and
// get Аки. Views and copy: `AkiWidgetViews.swift` / `AkiWidgetModel.swift`.

/// One small card, or its Lock Screen accessory, from a timeline entry.
struct AkiSmallWidgetEntryView: View {
    enum Kind { case limit, streak, balance, day }

    let kind: Kind
    let entry: SnapshotEntry

    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var renderingMode

    private var card: AkiCard {
        guard let snapshot = entry.snapshot else { return AkiCopy.emptyCard }
        let day = AkiDay(snapshot: snapshot, now: entry.date)
        switch kind {
        case .limit: return AkiCopy.limitCard(snapshot, day: day)
        case .streak: return AkiCopy.streakCard(day: day)
        case .balance: return AkiCopy.balanceCard(snapshot, day: day)
        case .day: return AkiCopy.dayCard(snapshot, day: day)
        }
    }

    var body: some View {
        let card = card
        Group {
            if family == .systemSmall {
                AkiSmallCardView(card: card, renderingMode: renderingMode)
            } else if let snapshot = entry.snapshot {
                AkiAccessoryView(
                    kind: kind == .streak ? .streak : .limit,
                    snapshot: snapshot,
                    day: AkiDay(snapshot: snapshot, now: entry.date),
                    family: family
                )
                .widgetURL(URL(string: card.deepLink))
            } else {
                AkiAccessoryEmptyView(family: family)
            }
        }
        .containerBackground(for: .widget) {
            AkiBackground(palette: card.palette)
        }
    }
}

/// Lock Screen without a snapshot: Аки asleep.
struct AkiAccessoryEmptyView: View {
    let family: WidgetFamily

    var body: some View {
        Group {
            switch family {
            case .accessoryInline:
                Text(LocalizedStringResource("aki.empty.big", defaultValue: "Открой Akifi"))
            case .accessoryRectangular:
                HStack(spacing: 6) {
                    AkiMascotView(mood: .sleepy, mono: true)
                        .frame(width: 44, height: 44)
                    Text(LocalizedStringResource("aki.empty.big", defaultValue: "Открой Akifi"))
                        .akiFont(14, .heavy)
                        .lineLimit(2)
                        .minimumScaleFactor(0.7)
                    Spacer(minLength: 0)
                }
            default:
                ZStack {
                    AccessoryWidgetBackground()
                    AkiMascotView(mood: .sleepy, mono: true).padding(9)
                }
            }
        }
        .widgetURL(URL(string: "akifi://home"))
    }
}

struct DailyLimitWidget: Widget {
    let kind = AkifiWidgetKind.dailyLimit

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: DailyLimitProvider()) { entry in
            AkiSmallWidgetEntryView(kind: .limit, entry: entry).akiSeason(entry.date)
        }
        .configurationDisplayName(
            Text(LocalizedStringResource("widget.dailyLimit.displayName", defaultValue: "Лимит на сегодня"))
        )
        .description(
            Text(LocalizedStringResource(
                "widget.dailyLimit.description",
                defaultValue: "Сколько можно потратить сегодня, чтобы уложиться в бюджет"
            ))
        )
        .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryRectangular, .accessoryInline])
        .contentMarginsDisabled()
    }
}

struct StreakWidget: Widget {
    let kind = AkifiWidgetKind.streak

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: StreakProvider()) { entry in
            AkiSmallWidgetEntryView(kind: .streak, entry: entry).akiSeason(entry.date)
        }
        .configurationDisplayName(
            Text(LocalizedStringResource("widget.streak.displayName", defaultValue: "Стрик"))
        )
        .description(
            Text(LocalizedStringResource(
                "widget.streak.description",
                defaultValue: "Сколько дней подряд вы записываете операции"
            ))
        )
        .supportedFamilies([.systemSmall, .accessoryCircular])
        .contentMarginsDisabled()
    }
}

struct BalanceWidget: Widget {
    let kind = AkifiWidgetKind.balance

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: BalanceProvider()) { entry in
            AkiSmallWidgetEntryView(kind: .balance, entry: entry).akiSeason(entry.date)
        }
        .configurationDisplayName(
            Text(LocalizedStringResource("widget.balance.displayName", defaultValue: "Баланс"))
        )
        .description(
            Text(LocalizedStringResource(
                "widget.balance.description",
                defaultValue: "Общий баланс всех счетов"
            ))
        )
        .supportedFamilies([.systemSmall])
        .contentMarginsDisabled()
    }
}

struct DaySummaryWidget: Widget {
    let kind = AkifiWidgetKind.daySummary

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: DaySummaryProvider()) { entry in
            AkiSmallWidgetEntryView(kind: .day, entry: entry).akiSeason(entry.date)
        }
        .configurationDisplayName(
            Text(LocalizedStringResource("widget.daySummary.displayName", defaultValue: "Итог дня"))
        )
        .description(
            Text(LocalizedStringResource(
                "widget.daySummary.description",
                defaultValue: "Доходы и расходы за сегодня"
            ))
        )
        .supportedFamilies([.systemSmall])
        .contentMarginsDisabled()
    }
}

// MARK: - «Сегодня» (medium / large)

struct TodayWidget: Widget {
    let kind = AkifiWidgetKind.today

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: DailyLimitProvider()) { entry in
            TodayWidgetEntryView(entry: entry).akiSeason(entry.date)
        }
        .configurationDisplayName(
            Text(LocalizedStringResource("widget.today.displayName", defaultValue: "Сегодня с Аки"))
        )
        .description(
            Text(LocalizedStringResource(
                "widget.today.description",
                defaultValue: "Лимит на день, стрик и быстрая запись — и Аки, который за этим следит"
            ))
        )
        .supportedFamilies([.systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}

private struct TodayWidgetEntryView: View {
    let entry: SnapshotEntry

    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        if let snapshot = entry.snapshot {
            let day = AkiDay(snapshot: snapshot, now: entry.date)
            let mood = AkiMoodResolver.mood(for: day, on: .limit)
            Group {
                if family == .systemLarge {
                    AkiTodayLargeView(snapshot: snapshot, day: day, date: entry.date, renderingMode: renderingMode)
                } else {
                    AkiTodayMediumView(snapshot: snapshot, day: day, renderingMode: renderingMode)
                }
            }
            .containerBackground(for: .widget) {
                AkiBackground(palette: AkiPalette.palette(mood))
            }
        } else {
            AkiTodayEmptyView(renderingMode: renderingMode)
                .containerBackground(for: .widget) {
                    AkiBackground(palette: AkiPalette.palette(.sleepy))
                }
        }
    }
}
