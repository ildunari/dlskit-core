import Foundation
import Testing
@testable import DLSAnalysis

private func samples(_ pairs: [(Double, Double)]) -> [TitrationSample] {
    pairs.map { TitrationSample(x: $0.0, y: $0.1) }
}

@Test func aSingleCrossingIsInterpolatedLinearlyBetweenItsBracketingPoints() throws {
    // ζ = 40 − 10 (pH − 2): exactly 0 at pH 6. Sampled every unit except 6.
    let data = samples([(2, 40), (3, 30), (4, 20), (5, 10), (7, -10), (8, -20)].shuffled())
    let result = ZeroCrossingAnalysis.analyze(data)
    #expect(result.outcome == .single)
    let crossing = try #require(result.single)
    #expect(crossing.kind == .interpolated)
    #expect(crossing.direction == .positiveToNegative)
    #expect(abs(crossing.x - 6) < 1e-12)
    #expect(crossing.lower.x == 5 && crossing.upper.x == 7)
    // One sample per level: no replicate error.
    #expect(crossing.standardError == nil)
    #expect(result.extrapolation == nil)
    #expect(result.range == 2...8)
}

@Test func aNonlinearCurveCrossesWhereTheChordDoesNotWhereTheCurveDoes() throws {
    // ζ = 38 tanh((4.7 − pH)/1.3), the synthetic file's model, sampled at 0.5 pH steps.
    let data = stride(from: 2.0, through: 10.0, by: 0.5).map { TitrationSample(x: $0, y: 38 * tanh((4.7 - $0) / 1.3)) }
    let crossing = try #require(ZeroCrossingAnalysis.analyze(data).single)
    // Linear between 4.5 and 5.0; tanh is nearly straight there, so within 0.005.
    let y1 = 38 * tanh(0.2 / 1.3), y2 = 38 * tanh(-0.3 / 1.3)
    #expect(abs(crossing.x - (4.5 - y1 * 0.5 / (y2 - y1))) < 1e-12)
    #expect(abs(crossing.x - 4.7) < 0.005)
}

@Test func noSignChangeIsFlaggedAndTheExtrapolationIsKeptApart() throws {
    // Positive everywhere, falling towards the high-pH end: 30, 20, 10 at pH 3, 4, 5.
    let result = ZeroCrossingAnalysis.analyze(samples([(3, 30), (4, 20), (5, 10)]))
    #expect(result.crossings.isEmpty)
    #expect(result.single == nil)
    #expect(result.outcome == .noSignChange(allPositive: true))
    let extrapolation = try #require(result.extrapolation)
    #expect(extrapolation.side == .aboveRange)
    #expect(abs(extrapolation.x - 6) < 1e-12)
    #expect(extrapolation.from.map(\.x) == [4, 5])
}

@Test func extrapolationUsesTheEndNearestZeroAndOnlyWhenItHeadsThere() {
    // All negative, nearest zero at the low end (−5 at pH 6, −20 at pH 7): the line
    // through those two reaches 0 mV below the range, at 6 − 1/3.
    let low = ZeroCrossingAnalysis.analyze(samples([(6, -5), (7, -20), (8, -30)]))
    #expect(low.outcome == .noSignChange(allPositive: false))
    #expect(low.extrapolation?.side == .belowRange)
    #expect(abs((low.extrapolation?.x ?? .nan) - (6 - 5.0 / 15.0)) < 1e-12)

    // The end nearest zero is flat (−10, −10), so no line heads to zero.
    let flat = ZeroCrossingAnalysis.analyze(samples([(6, -20), (7, -10), (8, -10)]))
    #expect(flat.extrapolation == nil)
}

@Test func multipleCrossingsAreAllReportedAndNoneIsPicked() {
    // +, −, + : two sign changes, at 4.5 and 6.5.
    let result = ZeroCrossingAnalysis.analyze(samples([(4, 10), (5, -10), (6, -10), (7, 10)]))
    #expect(result.outcome == .multiple)
    #expect(result.single == nil)
    #expect(result.crossings.map(\.x) == [4.5, 6.5])
    #expect(result.crossings.map(\.direction) == [.positiveToNegative, .negativeToPositive])
    #expect(result.extrapolation == nil)
}

@Test func duplicateXValuesAreAveragedWithTheirSampleSD() throws {
    let data = samples([(4, 9), (4, 11), (4, 10), (5, -12), (5, -8), (6, -20)])
    let levels = ZeroCrossingAnalysis.levels(data)
    #expect(levels.map(\.x) == [4, 5, 6])
    #expect(levels.map(\.count) == [3, 2, 1])
    #expect(levels.map(\.mean) == [10, -10, -20])
    // SD of 9, 10, 11 is 1; of −12, −8 is 2√2.
    #expect(abs((levels[0].standardDeviation ?? .nan) - 1) < 1e-12)
    #expect(abs((levels[1].standardDeviation ?? .nan) - 8.0.squareRoot()) < 1e-12)
    #expect(levels[2].standardDeviation == nil)

    let crossing = try #require(ZeroCrossingAnalysis.analyze(data).single)
    #expect(abs(crossing.x - 4.5) < 1e-12)
    // σx = Δx √(y2² s1² + y1² s2²) / Δy², with s the standard errors 1/√3 and 2.
    let s1 = 1 / 3.0.squareRoot(), s2 = 2.0
    let expected = 1 * (100 * s1 * s1 + 100 * s2 * s2).squareRoot() / 400
    #expect(abs((crossing.standardError ?? .nan) - expected) < 1e-12)
}

@Test func readingsWithinTheToleranceMergeAndOthersStayApart() {
    let data = samples([(4.00, 10), (4.004, 12), (4.01, 8), (5, -10)])
    let merged = ZeroCrossingAnalysis.levels(data, xTolerance: ZeroCrossingAnalysis.defaultPHTolerance)
    #expect(merged.map(\.count) == [2, 1, 1])
    #expect(abs(merged[0].x - 4.002) < 1e-12)
    #expect(abs(merged[0].xSpread - 0.004) < 1e-12)
    // A level is measured from its first reading, so a chain never grows past the tolerance.
    let chain = ZeroCrossingAnalysis.levels(samples([(4.000, 1), (4.004, 1), (4.008, 1)]), xTolerance: 0.005)
    #expect(chain.map(\.count) == [2, 1])
    #expect(ZeroCrossingAnalysis.levels(data).count == 4)
}

@Test func aMeasuredZeroBetweenOppositeSignsIsTheCrossingAndATouchIsNot() throws {
    let crossing = try #require(ZeroCrossingAnalysis.analyze(samples([(3, 10), (4, 0), (5, -10)])).single)
    #expect(crossing.kind == .measuredZero)
    #expect(crossing.x == 4)

    let touch = ZeroCrossingAnalysis.analyze(samples([(3, 10), (4, 0), (5, 10)]))
    #expect(touch.crossings.isEmpty)
    #expect(touch.unconfirmedZeros.map(\.x) == [4])
    #expect(touch.outcome == .noSignChange(allPositive: true))

    let atEnd = ZeroCrossingAnalysis.analyze(samples([(3, 10), (4, 5), (5, 0)]))
    #expect(atEnd.crossings.isEmpty)
    #expect(atEnd.unconfirmedZeros.map(\.x) == [5])
}

@Test func tooFewLevelsAndNonFiniteSamples() {
    #expect(ZeroCrossingAnalysis.analyze([]).outcome == .tooFewLevels)
    #expect(ZeroCrossingAnalysis.analyze(samples([(4, 10), (4, 12)])).outcome == .tooFewLevels)
    let result = ZeroCrossingAnalysis.analyze(samples([(4, 10), (.nan, -3), (5, .infinity), (6, -10)]))
    #expect(result.levels.count == 2)
    #expect(result.single?.x == 5)
}

@Test func valuesAreInterpolatedInsideTheRangeAndNeverExtrapolated() {
    let result = ZeroCrossingAnalysis.analyze(samples([(4, 20), (6, 0), (8, -40)]))
    #expect(result.value(at: 7) == -20)
    #expect(result.value(at: 4) == 20)
    #expect(result.value(at: 5) == 10)
    #expect(result.value(at: 8.01) == nil)
    #expect(result.value(at: 3.99) == nil)
}

@Test func relativeToleranceKeepsSmallConcentrationsDistinctAcrossOrdersOfMagnitude() {
    // CORE-03: 1e-8 and 2e-8 must stay distinct even when 10.0 is in the series.
    let data = samples([(1e-8, 20), (1e-8 * (1 + 5e-10), 22), (2e-8, 10), (10.0, -20)])
    let levels = ZeroCrossingAnalysis.levels(data, xTolerance: .relative(1e-9))
    #expect(levels.map(\.count) == [2, 1, 1])
    #expect(abs(levels[0].x - 1e-8) < 1e-16)
    #expect(levels[1].x == 2e-8)
    #expect(levels[2].x == 10.0)
}
