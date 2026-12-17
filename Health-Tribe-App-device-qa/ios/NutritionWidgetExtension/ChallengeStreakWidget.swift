import SwiftUI
import WidgetKit

struct ChallengeStreakEntry: TimelineEntry {
    let date: Date
    let challengeId: String
    let headline: String
    let subtext: String
    let currentDay: Int
    let durationDays: Int
    let progressPercent: Int
}

struct ChallengeStreakProvider: TimelineProvider {
    private let appGroupId = "group.com.healthtribe.app"
    private let snapshotKey = "challenge_streak_widget_v1"

    func placeholder(in context: Context) -> ChallengeStreakEntry {
        ChallengeStreakEntry(
            date: Date(),
            challengeId: "local_run_your_way",
            headline: "3/15 km",
            subtext: "Unlock Rs 500",
            currentDay: 4,
            durationDays: 10,
            progressPercent: 20
        )
    }

    func getSnapshot(in context: Context, completion: @escaping (ChallengeStreakEntry) -> Void) {
        completion(loadEntry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ChallengeStreakEntry>) -> Void) {
        let entry = loadEntry()
        let nextUpdate = Calendar.current.date(byAdding: .minute, value: 30, to: Date()) ?? Date()
        completion(Timeline(entries: [entry], policy: .after(nextUpdate)))
    }

    private func loadEntry() -> ChallengeStreakEntry {
        let defaults = UserDefaults(suiteName: appGroupId)
        guard let raw = defaults?.string(forKey: snapshotKey),
              let data = raw.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return ChallengeStreakEntry(
                date: Date(),
                challengeId: "local_run_your_way",
                headline: "3/15 km",
                subtext: "Unlock Rs 500",
                currentDay: 1,
                durationDays: 10,
                progressPercent: 20
            )
        }

        return ChallengeStreakEntry(
            date: Date(),
            challengeId: (json["challengeId"] as? String) ?? "",
            headline: (json["headline"] as? String) ?? "Challenge Streak",
            subtext: (json["subtext"] as? String) ?? "Unlock Rs 500",
            currentDay: (json["currentDay"] as? Int) ?? 1,
            durationDays: max(1, (json["durationDays"] as? Int) ?? 7),
            progressPercent: (json["progressPercent"] as? Int) ?? 0
        )
    }
}

struct ChallengeStreakWidgetView: View {
    let entry: ChallengeStreakEntry
    @Environment(\.widgetFamily) private var family

    private let cardGreen = Color(red: 5.0 / 255.0, green: 166.0 / 255.0, blue: 75.0 / 255.0)
    private let accentYellow = Color(red: 250.0 / 255.0, green: 204.0 / 255.0, blue: 21.0 / 255.0)

    private var visibleDays: [Int] {
        let maxPills = 7
        if entry.durationDays <= maxPills {
            return Array(1...entry.durationDays)
        }
        let start = min(max(1, entry.currentDay - 1), entry.durationDays - maxPills + 1)
        return Array(start..<(start + maxPills))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 8) {
                Image("WidgetLogo")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 24, height: 24)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

                VStack(alignment: .leading, spacing: 1) {
                    Text(entry.headline)
                        .font(.system(size: family == .systemSmall ? 14 : 18, weight: .bold, design: .rounded))
                        .foregroundColor(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)

                    Text(entry.subtext)
                        .font(.system(size: 10.5, weight: .medium, design: .rounded))
                        .foregroundColor(Color.white.opacity(0.9))
                        .lineLimit(1)
                }

                Spacer()
            }

            Spacer(minLength: 2)

            if family == .systemMedium {
                HStack(spacing: 4) {
                    HStack(spacing: 4) {
                        ForEach(visibleDays, id: \.self) { day in
                            let isCurrent = day == entry.currentDay
                            let isPast = day < entry.currentDay
                            Text("\(day)")
                                .font(.system(size: 9, weight: .bold, design: .rounded))
                                .foregroundColor((isCurrent || isPast) ? Color.black : Color.white.opacity(0.9))
                                .frame(maxWidth: .infinity)
                                .frame(height: 18)
                                .background(
                                    Circle()
                                        .fill(isCurrent ? accentYellow : (isPast ? accentYellow.opacity(0.8) : Color.clear))
                                )
                        }
                    }
                    .padding(.horizontal, 4)
                    .padding(.vertical, 2)
                    .background(Color.white.opacity(0.24))
                    .clipShape(Capsule())

                    Image(systemName: "trophy.fill")
                        .font(.system(size: 11))
                        .foregroundColor(accentYellow)
                        .padding(5)
                        .background(Color.white.opacity(0.92))
                        .clipShape(Circle())
                }
            } else {
                ProgressView(value: Double(min(max(entry.progressPercent, 0), 100)), total: 100)
                    .tint(accentYellow)
                Text("\(entry.currentDay)/\(entry.durationDays) days")
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundColor(.black)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.white)
                    .clipShape(Capsule())
            }
        }
        .padding(12)
        .background(cardGreen)
        .widgetURL(URL(string: "healthtribe://challenges?id=\(entry.challengeId)"))
    }
}

struct HealthTribeChallengeStreakWidget: Widget {
    let kind: String = "HealthTribeChallengeStreakWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: ChallengeStreakProvider()) { entry in
            if #available(iOS 17.0, *) {
                ChallengeStreakWidgetView(entry: entry)
                    .containerBackground(for: .widget) {
                        Color(red: 5.0 / 255.0, green: 166.0 / 255.0, blue: 75.0 / 255.0)
                    }
            } else {
                ChallengeStreakWidgetView(entry: entry)
            }
        }
        .configurationDisplayName("Challenge Streak")
        .description("Track your daily Running & Challenge streak on your Home Screen.")
        .supportedFamilies([.systemSmall, .systemMedium])
        .contentMarginsDisabled()
    }
}
