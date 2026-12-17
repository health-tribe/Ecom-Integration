import WidgetKit
import SwiftUI

struct HealthTribeNutritionWidget: Widget {
    let kind: String = "HealthTribeNutritionWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: NutritionProvider()) { entry in
            if #available(iOS 17.0, *) {
                NutritionWidgetView(entry: entry)
                    .containerBackground(for: .widget) {
                        Color(red: 5.0 / 255.0, green: 166.0 / 255.0, blue: 75.0 / 255.0)
                    }
            } else {
                NutritionWidgetView(entry: entry)
                    .background(Color(red: 5.0 / 255.0, green: 166.0 / 255.0, blue: 75.0 / 255.0))
            }
        }
        .configurationDisplayName("Health Tribe Meal Streak")
        .description("Track your Meal Streak and quick-log with camera or voice.")
        .supportedFamilies([.systemSmall])
        .contentMarginsDisabled()
    }
}

@main
struct NutritionWidgetExtensionBundle: WidgetBundle {
    var body: some Widget {
        HealthTribeNutritionWidget()
        HealthTribeChallengeStreakWidget()
    }
}
