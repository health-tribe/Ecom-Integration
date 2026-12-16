import Foundation

enum NutritionWidgetState: Equatable {
    case loggedOut
    case loading
    case stale(reason: String)
    case unavailable(reason: String)
    case loaded(NutritionSnapshot)
}

struct NutritionSnapshot: Equatable {
    let schemaVersion: Int
    let accountId: String?
    let sessionSeq: Int?
    let dataRevision: Int?
    let summaryDate: String
    let updatedAtEpochMs: Int64
    let caloriesConsumed: Int?
    let caloriesGoal: Int?
    let proteinConsumed: Int?
    let proteinGoal: Int?
    let carbsConsumed: Int?
    let carbsGoal: Int?
    let fiberConsumed: Int?
    let fiberGoal: Int?
    let fatConsumed: Int?
    let fatGoal: Int?

    var calorieProgress: Double? {
        guard let consumed = caloriesConsumed, let goal = caloriesGoal, goal > 0 else {
            return nil
        }
        return min(max(Double(consumed) / Double(goal), 0.0), 1.0)
    }

    var caloriePercentString: String {
        guard let consumed = caloriesConsumed, let goal = caloriesGoal, goal > 0 else {
            return "—"
        }
        let pct = Int(round((Double(consumed) / Double(goal)) * 100.0))
        return "\(pct)%"
    }

    static func parse(from jsonString: String?) -> NutritionWidgetState {
        guard let jsonString = jsonString, !jsonString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .unavailable(reason: "No snapshot available")
        }

        guard let data = jsonString.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return .unavailable(reason: "Malformed snapshot JSON")
        }

        guard let schemaVersion = json["schemaVersion"] as? Int, schemaVersion == 1 else {
            return .unavailable(reason: "Unsupported schema version")
        }

        let dataStatus = (json["dataStatus"] as? String)?.uppercased() ?? ""
        if dataStatus == "LOGGED_OUT" {
            return .loggedOut
        }
        if dataStatus == "LOADING" {
            return .loading
        }
        guard dataStatus == "TODAY_LOADED" else {
            return .unavailable(reason: "Unknown dataStatus: \(dataStatus)")
        }

        guard let summaryDate = json["summaryDate"] as? String, !summaryDate.isEmpty else {
            return .unavailable(reason: "Missing summaryDate")
        }

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.timeZone = TimeZone.current
        let todayStr = formatter.string(from: Date())

        if summaryDate != todayStr {
            return .stale(reason: "Snapshot date is not today (\(summaryDate) vs \(todayStr))")
        }

        let snapshot = NutritionSnapshot(
            schemaVersion: schemaVersion,
            accountId: json["accountId"] as? String,
            sessionSeq: json["sessionSeq"] as? Int,
            dataRevision: json["dataRevision"] as? Int,
            summaryDate: summaryDate,
            updatedAtEpochMs: (json["updatedAtEpochMs"] as? NSNumber)?.int64Value ?? 0,
            caloriesConsumed: parseStrictNonNegativeInt(json["caloriesConsumed"]),
            caloriesGoal: parseStrictNonNegativeInt(json["caloriesGoal"]),
            proteinConsumed: parseStrictNonNegativeInt(json["proteinConsumed"]),
            proteinGoal: parseStrictNonNegativeInt(json["proteinGoal"]),
            carbsConsumed: parseStrictNonNegativeInt(json["carbsConsumed"]),
            carbsGoal: parseStrictNonNegativeInt(json["carbsGoal"]),
            fiberConsumed: parseStrictNonNegativeInt(json["fiberConsumed"]),
            fiberGoal: parseStrictNonNegativeInt(json["fiberGoal"]),
            fatConsumed: parseStrictNonNegativeInt(json["fatConsumed"]),
            fatGoal: parseStrictNonNegativeInt(json["fatGoal"])
        )

        return .loaded(snapshot)
    }

    private static func parseStrictNonNegativeInt(_ value: Any?) -> Int? {
        guard let value = value else { return nil }
        if let intVal = value as? Int {
            return intVal >= 0 ? intVal : nil
        }
        if let numVal = value as? NSNumber {
            let intVal = numVal.intValue
            return intVal >= 0 ? intVal : nil
        }
        if let strVal = value as? String,
           let parsed = Int(strVal.trimmingCharacters(in: .whitespacesAndNewlines)) {
            return parsed >= 0 ? parsed : nil
        }
        return nil
    }
}
