import Foundation

// Every rule is named, individually toggleable, and logged with each run so a row is
// reproducible from its logged flags alone. (brief section 3, rule 6)
public struct NormalizationFlags: Codable, Sendable, Equatable {
    public var unitCanonicalization: Bool
    public var sourceDeduplication: Bool
    public var sleepIntervalMerge: Bool
    public var timeZoneAttribution: Bool
    public var gapDetection: Bool
    public var outlierFlagging: Bool
    public var dailyWeightedMean: Bool

    public init(
        unitCanonicalization: Bool = true,
        sourceDeduplication: Bool = true,
        sleepIntervalMerge: Bool = true,
        timeZoneAttribution: Bool = true,
        gapDetection: Bool = true,
        outlierFlagging: Bool = false,
        dailyWeightedMean: Bool = false
    ) {
        self.unitCanonicalization = unitCanonicalization
        self.sourceDeduplication = sourceDeduplication
        self.sleepIntervalMerge = sleepIntervalMerge
        self.timeZoneAttribution = timeZoneAttribution
        self.gapDetection = gapDetection
        self.outlierFlagging = outlierFlagging
        self.dailyWeightedMean = dailyWeightedMean
    }

    public static let `default` = NormalizationFlags()

    public static let allRuleNames: [String] = [
        "unitCanonicalization",
        "sourceDeduplication",
        "sleepIntervalMerge",
        "timeZoneAttribution",
        "gapDetection",
        "outlierFlagging",
        "dailyWeightedMean"
    ]

    public var enabledRuleNames: [String] {
        var names: [String] = []
        if unitCanonicalization { names.append("unitCanonicalization") }
        if sourceDeduplication { names.append("sourceDeduplication") }
        if sleepIntervalMerge { names.append("sleepIntervalMerge") }
        if timeZoneAttribution { names.append("timeZoneAttribution") }
        if gapDetection { names.append("gapDetection") }
        if outlierFlagging { names.append("outlierFlagging") }
        if dailyWeightedMean { names.append("dailyWeightedMean") }
        return names
    }
}
