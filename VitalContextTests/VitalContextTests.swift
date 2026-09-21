//
//  VitalContextTests.swift
//  VitalContextTests
//
//  Created by Luc Rieffel on 9/8/26.
//

import Testing
@testable import VitalContext

#if canImport(HealthDataKit)
import HealthDataKit
#endif

struct VitalContextTests {

    @Test func example() async throws {
        // Write your test here and use APIs like `#expect(...)` to check expected conditions.
        // Swift Testing Documentation
        // https://developer.apple.com/documentation/testing
    }

    #if canImport(HealthDataKit)
    // The factPack arm must reach FactPackContextBuilder through the real pipeline: the app's
    // ContextStrategyOption.factPack bridges to ContextStrategy.factPack, which makeContextBuilder
    // resolves to the fact-pack builder. Synthetic source + EchoEngine keep it deterministic and
    // offline — the fact pack is built regardless of model availability.
    @Test func factPackArmRoutesThroughPipeline() async throws {
        #expect(ContextStrategyOption.factPack.toContextStrategy() == .factPack)

        let runner = PipelineRunner(
            dataSource: .synthetic,
            contextStrategy: .factPack,
            condition: .semantic,
            normalization: NormalizationConfig(),
            shared: false,
            userID: "test-user",
            sessionID: nil,
            turnIndex: 0
        )

        let artifacts = try await runner.run(question: "How many steps did I take in the last 7 days?")

        // The built context came from the fact-pack arm, is non-empty, and is logged as factPack.
        #expect(artifacts.context?.strategy == .factPack)
        #expect(!(artifacts.context?.text.isEmpty ?? true))
        #expect(artifacts.record.contextStrategy == "factPack")
    }
    #endif

}
