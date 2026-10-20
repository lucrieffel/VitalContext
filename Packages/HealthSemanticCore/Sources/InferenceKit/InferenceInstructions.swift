import Foundation
import CryptoKit

// The model's instructions live in one versioned place so every logged run records which
// instruction text produced it. Bumping the text bumps the version. (brief phase 4)
public enum InferenceInstructions {
    public static let version = "instructions-2"

    public static let text = """
    You are a careful assistant that answers questions about a person's own health data. \
    You are given precomputed statistics in the context. Use ONLY those numbers. Never \
    compute, estimate, or infer values yourself; everything you need is already provided. \
    If the context indicates data is missing or insufficient, say so plainly and set \
    insufficientData to true. Keep prose to one or two sentences. Do not provide medical \
    advice, diagnosis, or treatment recommendations.
    """

    /// sha256 of the semantic-layer instructions, recorded with each semantic run. (A04)
    public static let textSHA256 = sha256Hex(Data(text.utf8))

    // MARK: Baseline (no semantic layer)

    // The no-semantic-layer baseline: there is no precomputed context. The model must drive
    // the queryHealthData tool itself, choosing the metric, window, and aggregation, and do
    // its own reasoning over the raw values the tool returns.
    //
    // The text is the contract file spec/instructions/baseline_tool.txt, bundled as a resource
    // and loaded byte-for-byte so each baseline request carries exactly the file and the recorded
    // sha256 matches global.model_input.instructions.baseline_tool. (A03)
    public static let baselineVersion = "baseline-tool-5"

    private static let baselineData: Data = {
        guard let url = Bundle.module.url(forResource: "baseline_tool", withExtension: "txt"),
              let data = try? Data(contentsOf: url) else {
            fatalError("InferenceKit resource baseline_tool.txt is missing from the bundle.")
        }
        return data
    }()

    public static let baselineText = String(decoding: baselineData, as: UTF8.self)

    /// sha256 of the baseline instructions file, recorded with each baseline run. (A03/A04)
    public static let baselineSHA256 = sha256Hex(baselineData)

    private static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
