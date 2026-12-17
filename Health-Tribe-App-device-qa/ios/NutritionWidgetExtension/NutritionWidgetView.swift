import SwiftUI
import WidgetKit

struct NutritionWidgetView: View {
    let entry: NutritionEntry

    private let cardGreen = Color(red: 5.0 / 255.0, green: 166.0 / 255.0, blue: 75.0 / 255.0) // #05A64B

    private var mealChallengeText: (headline: String, subtext: String) {
        let defaults = UserDefaults(suiteName: "group.com.healthtribe.app")
        guard let raw = defaults?.string(forKey: "challenge_streak_widget_v1"),
              let data = raw.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (json["activityUnit"] as? String) == "meals" else {
            return ("Snap or log meal", "KLIK Your Meal")
        }
        let headline = (json["headline"] as? String) ?? "Snap or log meal"
        let subtext = (json["subtext"] as? String) ?? "KLIK Your Meal"
        return (headline, subtext)
    }

    var body: some View {
        let text = mealChallengeText
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 6) {
                Image("WidgetLogo")
                    .resizable()
                    .scaledToFit()
                    .frame(height: 22)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

                Text("MEAL STREAK")
                    .font(.system(size: 9, weight: .heavy))
                    .tracking(0.6)
                    .foregroundColor(Color.white.opacity(0.9))

                Spacer()
            }

            Spacer(minLength: 4)

            Text(text.headline)
                .font(.system(size: 15, weight: .bold, design: .rounded))
                .foregroundColor(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.8)

            Text(text.subtext)
                .font(.system(size: 10.5, weight: .medium, design: .rounded))
                .foregroundColor(Color.white.opacity(0.88))
                .lineLimit(1)

            Spacer(minLength: 6)

            HStack(spacing: 14) {
                actionButton(
                    url: "healthtribe://camera",
                    accessibilityLabel: "Snap",
                    isShutter: true
                )
                actionButton(
                    url: "healthtribe://voice",
                    accessibilityLabel: "Speak",
                    isShutter: false
                )
            }
        }
        .padding(12)
        .background(cardGreen)
        .widgetURL(URL(string: "healthtribe://camera"))
    }

    @ViewBuilder
    private func actionButton(url: String, accessibilityLabel: String, isShutter: Bool) -> some View {
        if #available(iOS 17.0, *) {
            Link(destination: URL(string: url)!) {
                buttonContent(accessibilityLabel: accessibilityLabel, isShutter: isShutter)
            }
            .buttonStyle(.plain)
        } else {
            buttonContent(accessibilityLabel: accessibilityLabel, isShutter: isShutter)
        }
    }

    private func buttonContent(accessibilityLabel: String, isShutter: Bool) -> some View {
        Group {
            if isShutter {
                Image("shutter")
                    .renderingMode(.original)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 38, height: 38)
            } else {
                Image("VoiceLoggingMic")
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .foregroundColor(.white)
                    .frame(width: 38, height: 38)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityLabel(accessibilityLabel)
    }
}
