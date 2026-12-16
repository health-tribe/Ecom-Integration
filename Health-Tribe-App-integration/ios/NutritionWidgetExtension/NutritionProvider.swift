import WidgetKit
import SwiftUI

struct NutritionEntry: TimelineEntry {
    let date: Date
    let state: NutritionWidgetState
}

struct NutritionProvider: TimelineProvider {
    private let appGroupId = "group.com.healthtribe.app"
    private let snapshotKey = "nutrition_widget_snapshot_v1"

    func placeholder(in context: Context) -> NutritionEntry {
        NutritionEntry(
            date: Date(),
            state: .loaded(
                NutritionSnapshot(
                    schemaVersion: 1,
                    accountId: "preview_user",
                    sessionSeq: 1,
                    dataRevision: 1,
                    summaryDate: "2026-10-29",
                    updatedAtEpochMs: 0,
                    caloriesConsumed: 200,
                    caloriesGoal: 3500,
                    proteinConsumed: 12,
                    proteinGoal: 120,
                    carbsConsumed: 60,
                    carbsGoal: 120,
                    fiberConsumed: 5,
                    fiberGoal: 60,
                    fatConsumed: 10,
                    fatGoal: 70
                )
            )
        )
    }

    func getSnapshot(in context: Context, completion: @escaping (NutritionEntry) -> Void) {
        if context.isPreview {
            completion(placeholder(in: context))
            return
        }
        let state = fetchCurrentState()
        completion(NutritionEntry(date: Date(), state: state))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<NutritionEntry>) -> Void) {
        let currentState = fetchCurrentState()
        let now = Date()

        let calendar = Calendar.current
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) ?? now
        let nextMidnight = calendar.startOfDay(for: tomorrow)

        var entries: [NutritionEntry] = [
            NutritionEntry(date: now, state: currentState)
        ]

        // Only schedule rollover to stale state if today's data is currently loaded
        if case .loaded = currentState {
            entries.append(
                NutritionEntry(date: nextMidnight, state: .stale(reason: "Midnight rollover"))
            )
        }

        let timeline = Timeline(entries: entries, policy: .after(nextMidnight))
        completion(timeline)
    }

    private func fetchCurrentState() -> NutritionWidgetState {
        let defaults = UserDefaults(suiteName: appGroupId)
        let rawSnapshot = defaults?.string(forKey: snapshotKey)
        return NutritionSnapshot.parse(from: rawSnapshot)
    }
}
