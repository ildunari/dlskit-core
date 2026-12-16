import DLSAnalysis
import Foundation
import Testing
@testable import DLSPlot

@Test func logAxisMapsDecadesEvenly() throws {
    #expect(AxisScale.logarithmic.axisValue(1000) == 3)
    #expect(AxisScale.logarithmic.axisValue(0) == nil)
    #expect(AxisScale.logarithmic.axisValue(-5) == nil)
    #expect(AxisScale.linear.axisValue(.nan) == nil)
    let mapping = PlotMapping(
        viewport: PlotViewport(x: 0...5, y: 0...1),
        frame: PlotRect(x: 10, y: 0, width: 500, height: 100),
        xScale: .logarithmic,
        yScale: .linear
    )
    #expect(try #require(mapping.viewX(1)) == 10)
    #expect(try #require(mapping.viewX(1000)) == 310)
    #expect(abs(mapping.dataX(310) - 1000) < 1e-9)
    #expect(try #require(mapping.viewY(0)) == 100)
    #expect(mapping.viewX(0) == nil)
}

@Test func logTicksLabelDecadesCompactly() {
    let ticks = AxisTicks.ticks(for: log10(0.5)...5, scale: .logarithmic, length: 800)
    let labels = ticks.filter(\.isMajor).compactMap(\.label)
    #expect(labels == ["1", "10", "100", "1k", "10k", "100k"])
    #expect(ticks.contains { !$0.isMajor && $0.label == nil })
}

@Test func logTicksThinLabelsWhenNarrow() {
    let ticks = AxisTicks.ticks(for: -1...7, scale: .logarithmic, length: 160)
    let labelled = ticks.filter { $0.label != nil }
    #expect(labelled.count <= 5)
    #expect(labelled.count >= 2)
}

@Test func logAxisUnderADecadeFallsBackToRoundValues() {
    let ticks = AxisTicks.ticks(for: log10(120)...log10(180), scale: .logarithmic, length: 400)
    #expect(ticks.count >= 3)
    #expect(ticks.allSatisfy { $0.label != nil && $0.value >= 120 && $0.value <= 180 })
}

@Test func logAxisWithoutAPowerOfTenStillGetsLabels() {
    let ticks = AxisTicks.ticks(for: log10(150)...log10(950), scale: .logarithmic, length: 120)
    #expect(ticks.filter { $0.label != nil }.count >= 2)
}

@Test func residualPanelCanShareTheMainXExtent() {
    let series = PlotSeries(id: "r", name: "R", points: [PlotPoint(x: 10, y: 0), PlotPoint(x: 100, y: 0)])
    let model = PlotModel(title: "", xLabel: "", yLabel: "", xScale: .logarithmic, yScale: .linear, series: [series])
    #expect(PreparedPlot(model, sharedXExtent: -1...5).xExtent == -1...5)
    #expect(PreparedPlot(model).xExtent == 1...2)
}

@Test func automaticYUsesOnlyVisiblePoints() {
    let series = PlotSeries(id: "s", name: "S", points: (1...100).map { PlotPoint(x: Double($0), y: Double($0)) })
    let plot = PreparedPlot(PlotModel(title: "", xLabel: "", yLabel: "", xScale: .linear, yScale: .linear, series: [series]))
    #expect(plot.yExtent(inAxisX: 10...20) == 10...20)
    #expect(plot.yExtent(inAxisX: 200...300) == nil)
}

@Test func automaticYFollowsTheLineBetweenTwoSamples() throws {
    // Points marks draw no line; a line with the default mark is smoothed, so this
    // checks the straight-segment path with a dense-enough-to-skip-smoothing stand-in:
    // a fit line (fits are never smoothed).
    let series = PlotSeries(id: "s", name: "S", points: [PlotPoint(x: 0, y: 0), PlotPoint(x: 10, y: 100), PlotPoint(x: 20, y: 0)], style: SeriesStyle(role: .fit))
    let plot = PreparedPlot(PlotModel(title: "", xLabel: "", yLabel: "", xScale: .linear, yScale: .linear, series: [series]))
    let extent = try #require(plot.yExtent(inAxisX: 1...2))
    #expect(abs(extent.lowerBound - 10) < 1e-9)
    #expect(abs(extent.upperBound - 20) < 1e-9)
}

@Test func automaticYCoversWholeBarsAtTheWindowEdges() throws {
    let series = PlotSeries(id: "s", name: "S", points: [PlotPoint(x: 0, y: 0), PlotPoint(x: 10, y: 100), PlotPoint(x: 20, y: 0)], style: SeriesStyle(mark: .bars))
    let plot = PreparedPlot(PlotModel(title: "", xLabel: "", yLabel: "", xScale: .linear, yScale: .linear, series: [series]))
    let extent = try #require(plot.yExtent(inAxisX: 6...8))
    #expect(extent.upperBound == 100)
    // A window wholly in the first bar's half ignores the tall neighbour.
    let left = try #require(plot.yExtent(inAxisX: 1...2))
    #expect(left.upperBound == 0)
}

@Test func automaticYFollowsTheSmoothedCurve() throws {
    let series = PlotSeries(id: "s", name: "S", points: [PlotPoint(x: 0, y: 0), PlotPoint(x: 10, y: 100), PlotPoint(x: 20, y: 0), PlotPoint(x: 30, y: 0)])
    let prepared = PreparedSeries(series, xScale: .linear, yScale: .linear)
    let tangents = try #require(prepared.smoothTangents)
    let plot = PreparedPlot(PlotModel(title: "", xLabel: "", yLabel: "", xScale: .linear, yScale: .linear, series: [series]))
    let extent = try #require(plot.yExtent(inAxisX: 1...2))
    let a = MonotoneCubic.value(at: 1, segment: 0, x: prepared.axisX, y: prepared.axisY, tangents: tangents)
    let b = MonotoneCubic.value(at: 2, segment: 0, x: prepared.axisX, y: prepared.axisY, tangents: tangents)
    #expect(abs(extent.lowerBound - min(a, b)) < 1e-9)
    #expect(abs(extent.upperBound - max(a, b)) < 1e-9)
}

@Test func monotoneCubicNeverOvershoots() {
    let x: [Double] = [0, 1, 2, 3, 4], y: [Double] = [0, 0, 10, 0, 0]
    let tangents = MonotoneCubic.tangents(x: x, y: y)
    for segment in 0..<4 {
        for step in 0...10 {
            let value = MonotoneCubic.value(at: Double(segment) + Double(step) / 10, segment: segment, x: x, y: y, tangents: tangents)
            #expect(value >= min(y[segment], y[segment + 1]) - 1e-9)
            #expect(value <= max(y[segment], y[segment + 1]) + 1e-9)
        }
    }
}

@Test func wideLogAxesWithoutDecadesDoNotTrap() {
    let ticks = AxisTicks.ticks(for: log10(150)...log10(950), scale: .logarithmic, length: 900)
    #expect(ticks.filter { $0.label != nil }.count >= 2)
}

@Test func histogramsShowTheirOuterBinEdges() {
    let series = PlotSeries(id: "s", name: "S", points: [PlotPoint(x: 1, y: 1), PlotPoint(x: 10, y: 2), PlotPoint(x: 100, y: 3)], style: SeriesStyle(mark: .bars))
    let plot = PreparedPlot(PlotModel(title: "", xLabel: "", yLabel: "", xScale: .logarithmic, yScale: .linear, series: [series]))
    #expect(plot.xExtent == -0.5...2.5)
}

@Test func linearTicksAreRound() {
    let ticks = AxisTicks.linear(0...1, targetCount: 5)
    #expect(ticks.map(\.label) == ["0.0", "0.2", "0.4", "0.6", "0.8", "1.0"])
    #expect(AxisTicks.linear(-0.01...0.01, targetCount: 2).map(\.label) == ["-0.01", "0.00", "0.01"])
    #expect(AxisTicks.formatCompact(1500) == "1.5k")
    #expect(AxisTicks.formatCompact(0.0001) == "1e-4")
    #expect(AxisTicks.formatCompact(100_000) == "100k")
}

@Test func decimationBoundsPointsAndKeepsSpikes() {
    let trace = SyntheticDLS.longTrace(count: 100_000)
    let prepared = PreparedSeries(trace, xScale: .linear, yScale: .linear)
    let range = prepared.axisX.first!...prepared.axisX.last!
    let kept = MinMaxDecimator.indices(axisX: prepared.axisX, axisY: prepared.axisY, ascending: prepared.isAscending, xRange: range, columns: 500)
    #expect(kept.count <= 500 * 4 + 8)
    let maxY = prepared.axisY.max()!
    #expect(kept.contains { prepared.axisY[$0] == maxY })
    #expect(kept == kept.sorted())
}

@Test func zoomKeepsTheAnchorInPlace() throws {
    let plot = PreparedPlot(PlotBuilder.correlograms([SyntheticDLS.correlogram(id: "a", name: "A", diameterNanometers: 140)]))
    let anchor = PlotPoint(x: 2, y: 0.5)
    let full = PlotNavigator.viewport(plot, window: .automatic)
    let zoomed = PlotNavigator.zoom(plot, window: .automatic, factor: 2, around: anchor)
    let x = try #require(zoomed.x)
    let before = (anchor.x - full.x.lowerBound) / full.xSpan
    let after = (anchor.x - x.lowerBound) / (x.upperBound - x.lowerBound)
    #expect(abs(before - after) < 1e-9)
    #expect(abs((x.upperBound - x.lowerBound) - full.xSpan / 2) < 1e-9)
    #expect(zoomed.y == nil)
}

@Test func zoomingOutPastAllDataReturnsToAutomatic() {
    let plot = PreparedPlot(PlotBuilder.correlograms([SyntheticDLS.correlogram(id: "a", name: "A", diameterNanometers: 140)]))
    let zoomedIn = PlotNavigator.zoom(plot, window: .automatic, factor: 4, around: PlotPoint(x: 1, y: 0))
    let back = PlotNavigator.zoom(plot, window: zoomedIn, factor: 0.1, around: PlotPoint(x: 1, y: 0))
    #expect(back.x == nil)
}

@Test func zoomCannotGoBelowTheMinimumSpan() throws {
    let plot = PreparedPlot(PlotBuilder.correlograms([SyntheticDLS.correlogram(id: "a", name: "A", diameterNanometers: 140)]))
    let window = PlotNavigator.zoom(plot, window: .automatic, factor: 1e6, around: PlotPoint(x: 2, y: 0))
    let x = try #require(window.x)
    #expect(abs((x.upperBound - x.lowerBound) - PlotNavigator.minimumXSpan(plot)) < 1e-9)
}

@Test func panningKeepsAutomaticYAndStaysOverData() throws {
    let plot = PreparedPlot(PlotBuilder.correlograms([SyntheticDLS.correlogram(id: "a", name: "A", diameterNanometers: 140)]))
    let window = PlotNavigator.zoom(plot, window: .automatic, factor: 4, around: PlotPoint(x: 2, y: 0))
    let viewport = PlotNavigator.viewport(plot, window: window)
    let mapping = PlotMapping(viewport: viewport, frame: PlotRect(x: 0, y: 0, width: 400, height: 300), xScale: .logarithmic, yScale: .linear)
    let panned = PlotNavigator.pan(plot, window: window, mapping: mapping, viewDX: 10_000, viewDY: 50)
    #expect(panned.y == nil)
    let x = try #require(panned.x)
    #expect(abs(x.lowerBound - PlotNavigator.fullX(plot).lowerBound) < 1e-9)
    #expect(abs((x.upperBound - x.lowerBound) - viewport.xSpan) < 1e-9)
}

@Test func zoomBoxSetsBothAxesAndIgnoresClicks() throws {
    let plot = PreparedPlot(PlotBuilder.correlograms([SyntheticDLS.correlogram(id: "a", name: "A", diameterNanometers: 140)]))
    let viewport = PlotNavigator.viewport(plot, window: .automatic)
    let mapping = PlotMapping(viewport: viewport, frame: PlotRect(x: 0, y: 0, width: 400, height: 300), xScale: .logarithmic, yScale: .linear)
    #expect(PlotNavigator.zoomBox(plot, window: .automatic, mapping: mapping, rect: PlotRect(x: 10, y: 10, width: 2, height: 3)) == nil)
    let box = try #require(PlotNavigator.zoomBox(plot, window: .automatic, mapping: mapping, rect: PlotRect(x: 100, y: 50, width: 100, height: 100)))
    #expect(box.x != nil)
    #expect(box.y != nil)
    let horizontal = try #require(PlotNavigator.zoomBox(plot, window: .automatic, mapping: mapping, rect: PlotRect(x: 100, y: 50, width: 100, height: 1)))
    #expect(horizontal.y == nil)
}

@Test func anXOnlyZoomBoxKeepsAManualYRange() throws {
    let plot = PreparedPlot(PlotBuilder.correlograms([SyntheticDLS.correlogram(id: "a", name: "A", diameterNanometers: 140)]))
    let manual = PlotWindow(x: 0...3, y: 0.2...0.6)
    let viewport = PlotNavigator.viewport(plot, window: manual)
    let mapping = PlotMapping(viewport: viewport, frame: PlotRect(x: 0, y: 0, width: 400, height: 300), xScale: .logarithmic, yScale: .linear)
    let next = try #require(PlotNavigator.zoomBox(plot, window: manual, mapping: mapping, rect: PlotRect(x: 100, y: 50, width: 100, height: 2)))
    #expect(next.y == 0.2...0.6)
    #expect(next.x != manual.x)
}

@Test func automaticYStartsAtZeroForDistributions() {
    let distribution = SyntheticDLS.distribution(id: "d", name: "D", modes: [.init(diameterNanometers: 150)])
    let plot = PreparedPlot(PlotBuilder.sizeDistributions([distribution], weighting: .intensity).model)
    let y = PlotNavigator.automaticY(plot, xRange: PlotNavigator.fullX(plot))
    #expect(y.lowerBound == 0)
    #expect(y.upperBound > distribution.intensityPercent.max()!)
}

@Test func readoutFindsTheNearestPointOfEachSeries() throws {
    let a = PlotSeries(id: "a", name: "A", points: [PlotPoint(x: 1, y: 1), PlotPoint(x: 10, y: 2), PlotPoint(x: 100, y: 3)])
    let b = PlotSeries(id: "b", name: "B", points: [PlotPoint(x: 1000, y: 9)])
    let plot = PreparedPlot(PlotModel(title: "", xLabel: "", yLabel: "", xScale: .logarithmic, yScale: .linear, series: [a, b]))
    let readout = PlotReadout.read(plot, atAxisX: log10(12), maximumDistance: 0.5)
    #expect(readout.entries.map(\.seriesID) == ["a"])
    #expect(readout.entries[0].y == 2)
    #expect(abs(readout.x - 12) < 1e-9)
}

@Test func rangeSummaryGivesShareAndWeightedMean() throws {
    let series = PlotSeries(id: "d", name: "D", points: [
        PlotPoint(x: 10, y: 10), PlotPoint(x: 100, y: 30), PlotPoint(x: 200, y: 10), PlotPoint(x: 1000, y: 50),
    ])
    let summary = RangeSummary.summary(series, range: 80...300)
    #expect(abs(summary.percentOfTotal - 40) < 1e-9)
    #expect(abs(try #require(summary.weightedMean) - 125) < 1e-9)
    #expect(RangeSummary.summary(series, range: 1...5).weightedMean == nil)
}

@Test func syntheticCorrelogramDecaysWhereStokesEinsteinSays() {
    // 142 nm in water: Γ ≈ 3.3e3 /s, so g2 − 1 halves near 100 µs (Figma 07 shows ~200 µs).
    let gamma = SyntheticDLS.decayRate(diameterNanometers: 142)
    #expect(gamma > 2_000 && gamma < 5_000)
    let curve = SyntheticDLS.correlogram(id: "a", name: "A", diameterNanometers: 142, noise: 0)
    #expect(abs(curve.g2MinusOne.first! - 0.92) < 0.01)
    #expect(curve.g2MinusOne.last! < 0.001)
    let half = zip(curve.lagMicroseconds, curve.g2MinusOne).first { $0.1 < 0.46 }!.0
    #expect(half > 30 && half < 400)
}

@Test func correlogramModelHasFitsAndResiduals() throws {
    let measured = SyntheticDLS.correlogram(id: "r1", name: "Run 1", diameterNanometers: 142, noise: 0.002)
    let fit = try SyntheticDLS.fitter(diameterNanometers: 142).fit(measured)
    let model = PlotBuilder.correlograms([measured], fits: [fit])
    #expect(model.series.map(\.style.role) == [.data, .fit])
    #expect(model.series[0].style.mark == .points)
    #expect(model.series[1].style.colorIndex == nil)
    #expect(model.xScale == .logarithmic)
    let residuals = try #require(PlotBuilder.correlogramResiduals([measured], fits: [fit]))
    let values = residuals.series.first { $0.style.role == .data }!.points.map(\.y)
    #expect(values.count == measured.lagMicroseconds.count)
    #expect(values.allSatisfy { abs($0) < 0.02 })
    #expect(PlotBuilder.correlogramResiduals([measured], fits: []) == nil)
}

@Test func fitValueInterpolatesInLogLag() throws {
    let fit = CorrelogramFit(id: "f", correlogramID: "c", method: "m", lagMicroseconds: [1, 100], g2MinusOne: [1, 0])
    #expect(try #require(fit.value(atLagMicroseconds: 10)) == 0.5)
    #expect(fit.value(atLagMicroseconds: 1000) == nil)
    #expect(fit.value(atLagMicroseconds: 100) == 0)
}

@Test func distributionOverlayMarksAveragesAndMissingWeightings() {
    var noVolume = SyntheticDLS.distribution(id: "b", name: "B", modes: [.init(diameterNanometers: 100)])
    noVolume.volumePercent = nil
    let average = SyntheticDLS.distribution(id: "avg", name: "Average", modes: [.init(diameterNanometers: 150)], isAverage: true)
    let result = PlotBuilder.sizeDistributions([noVolume, average], weighting: .volume)
    #expect(result.missing == ["B"])
    #expect(result.model.series.map(\.id) == ["avg"])
    #expect(result.model.series[0].style.dashed)
    #expect(result.model.series[0].style.colorIndex == 1)
}

@Test func emptyWeightingsCountAsMissing() {
    let empty = DistributionSeries(id: "e", name: "E", diametersNanometers: [1, 2], intensityPercent: [])
    let result = PlotBuilder.sizeDistributions([empty], weighting: .intensity)
    #expect(result.missing == ["E"])
    #expect(result.model.series.isEmpty)
}

@Test func numberWeightingShiftsWeightToSmallerSizes() throws {
    let distribution = SyntheticDLS.distribution(id: "d", name: "D", modes: [
        .init(diameterNanometers: 20, weight: 0.2), .init(diameterNanometers: 300, weight: 1),
    ])
    let number = try #require(distribution.numberPercent)
    let peakIndex = number.indices.max { number[$0] < number[$1] }!
    #expect(distribution.diametersNanometers[peakIndex] < 50)
    #expect(abs(number.reduce(0, +) - 100) < 1e-6)
}

@Test func shortLinearAxesStillGetThreeLabels() {
    let ticks = AxisTicks.ticks(for: -0.0065...0.0065, scale: .linear, length: 105, spacing: 42)
    #expect(ticks.count >= 3)
    #expect(ticks.contains { $0.value == 0 })
}

@Test func mieConverterAgreesWithRayleighForSmallParticlesOnly() throws {
    let small = DistributionSeries(id: "s", name: "S", diametersNanometers: [2, 4, 8], intensityPercent: [30, 40, 30])
    let mie = MieDistributionConverter.polystyreneInWater
    let rayleigh = RayleighDistributionConverter()
    for weighting in [SizeWeighting.volume, .number] {
        for (a, b) in zip(try mie.convert(small, to: weighting), try rayleigh.convert(small, to: weighting)) {
            #expect(abs(a - b) < 0.05)
        }
    }
    let large = DistributionSeries(id: "l", name: "L", diametersNanometers: [100, 400], intensityPercent: [50, 50])
    let mieVolume = try mie.convert(large, to: .volume)
    let rayleighVolume = try rayleigh.convert(large, to: .volume)
    #expect(abs(mieVolume.reduce(0, +) - 100) < 1e-9)
    #expect(mieVolume[1] > 5 * rayleighVolume[1])
    #expect(try mie.convert(large, to: .intensity) == [50, 50])
    let empty = DistributionSeries(id: "e", name: "E", diametersNanometers: [100, 200], intensityPercent: [0, 0])
    #expect(try mie.convert(empty, to: .number) == [0, 0])
}

@Test func mieConverterUsesTheDetectorAngle() throws {
    // 600 nm latex sits near a scattering minimum at one angle but not the other,
    // so the volume split between 100 and 600 nm must change with the angle.
    let series = DistributionSeries(id: "a", name: "A", diametersNanometers: [100, 600], intensityPercent: [50, 50])
    var side = MieDistributionConverter.polystyreneInWater
    side.optics.scatteringAngleDegrees = 90
    let back = try MieDistributionConverter.polystyreneInWater.convert(series, to: .volume)
    let ninety = try side.convert(series, to: .volume)
    #expect(abs(back[1] - ninety[1]) > 1)
}

@Test func residualsCoverEveryFitOfACorrelogram() throws {
    let measured = CorrelogramSeries(id: "c", name: "C", lagMicroseconds: [1, 10, 100], g2MinusOne: [0.9, 0.5, 0.1])
    let first = CorrelogramFit(id: "c/a", correlogramID: "c", method: "Cumulants fit", lagMicroseconds: [1, 100], g2MinusOne: [0.9, 0.1])
    let second = CorrelogramFit(id: "c/b", correlogramID: "c", method: "CONTIN fit", lagMicroseconds: [1, 10, 100], g2MinusOne: [0.9, 0.5, 0.1])
    let residuals = try #require(PlotBuilder.correlogramResiduals([measured], fits: [first, second]))
    let data = residuals.series.filter { $0.style.role == .data }
    #expect(data.map(\.name) == ["Cumulants fit", "CONTIN fit"])
    // Same color slots as the fit lines in `correlograms(_:fits:)`.
    let fitColors = PlotBuilder.correlograms([measured], fits: [first, second]).series
        .filter { $0.style.role == .fit }.map(\.style.colorIndex)
    #expect(data.map(\.style.colorIndex) == fitColors)
    #expect(fitColors == [nil, 1])
    #expect(data[1].points.allSatisfy { $0.y == 0 })
}

@Test func linearTicksEndOnAWindowNarrowerThanDoublesResolve() {
    // 9 ± 1e-15: the tick index passes 2^53, where k + 1 == k.
    #expect(AxisTicks.linear(9.0...(9.0 + 3.6e-15), targetCount: 10).count < 1000)
    #expect(AxisTicks.linear(0.9...0.9.nextUp, targetCount: 10).count < 1000)
    #expect(AxisTicks.linear(0...1, targetCount: 10).count == 11)
}

@Test func weightingOverlayKeepsEachWeightingsColorAndListsMissingOnes() {
    let record = DistributionSeries(
        id: "r", name: "R", diametersNanometers: [10, 100, 1000],
        intensityPercent: [10, 80, 10], numberPercent: [70, 29, 1]
    )
    let markers = [PlotMarker(id: "d50", x: 100, label: "D50 100.0")]
    let result = PlotBuilder.sizeDistribution(record, weightings: [.intensity, .volume, .number], markers: markers)
    #expect(result.missing == [.volume])
    #expect(result.model.series.map(\.name) == ["Intensity", "Number"])
    #expect(result.model.series.map(\.style.colorIndex) == [0, 2])
    #expect(result.model.series.map(\.style.dashed) == [false, true])
    #expect(result.model.markers == markers)
    // Markers are not data, so they don't move the automatic range.
    let plot = PreparedPlot(result.model)
    #expect(PlotNavigator.fullX(plot) == PlotNavigator.fullX(PreparedPlot(PlotBuilder.sizeDistribution(record, weightings: [.intensity, .number]).model)))
}

@Test func singleWeightingIsNamedAfterTheRecord() {
    let record = DistributionSeries(id: "r", name: "R", diametersNanometers: [10, 100], intensityPercent: [40, 60])
    let result = PlotBuilder.sizeDistribution(record, weightings: [.intensity], xScale: .linear)
    #expect(result.model.series.map(\.name) == ["R"])
    #expect(result.model.xScale == .linear)
    #expect(result.model.yLabel == "Intensity (%)")
}

@Test func bandsOrderTheirEdgesAndLeaveTheRangeAlone() {
    let band = PlotBand(id: "guide", lower: 30, upper: -30, label: "|ZP| < 30 mV", tone: .caution)
    #expect(band.lower == -30)
    #expect(band.upper == 30)
    let series = [PlotSeries(id: "z", name: "Z", points: [PlotPoint(x: -60, y: 0), PlotPoint(x: -28, y: 100), PlotPoint(x: -10, y: 0)])]
    let plain = PlotModel(title: "", xLabel: "", yLabel: "", xScale: .linear, yScale: .linear, series: series)
    var banded = plain
    banded.bands = [PlotBand(id: "wide", lower: -150, upper: 150)]
    // A band is a guide, not data: it doesn't widen the automatic x range.
    #expect(PlotNavigator.fullX(PreparedPlot(banded)) == PlotNavigator.fullX(PreparedPlot(plain)))
}

@Test func aStraightSegmentsLineIsNotSmoothedAndItsRangeIsLinear() throws {
    let points = [PlotPoint(x: 0, y: 0), PlotPoint(x: 10, y: 100), PlotPoint(x: 20, y: 0), PlotPoint(x: 30, y: 0)]
    let series = PlotSeries(id: "s", name: "S", points: points, style: SeriesStyle(straightSegments: true))
    #expect(PreparedSeries(series, xScale: .linear, yScale: .linear).smoothTangents == nil)
    let plot = PreparedPlot(PlotModel(title: "", xLabel: "", yLabel: "", xScale: .linear, yScale: .linear, series: [series]))
    // Between x = 1 and 2 the straight line runs from 10 to 20.
    let extent = try #require(plot.yExtent(inAxisX: 1...2))
    #expect(abs(extent.lowerBound - 10) < 1e-9)
    #expect(abs(extent.upperBound - 20) < 1e-9)
}

@Test func zeroFrameMappingNeverProducesNaNOrTraps() {
    // CORE-05
    let viewport = PlotViewport(x: 0...10, y: 0...100)
    let mapping = PlotMapping(viewport: viewport, frame: PlotRect(x: 5, y: 5, width: 0, height: 0), xScale: .linear, yScale: .linear)
    #expect(mapping.axisX(5).isFinite)
    #expect(mapping.axisY(5).isFinite)
    #expect(mapping.viewport(for: PlotRect(x: 0, y: 0, width: 10, height: 10)) == viewport)
}

@Test func subDecadeLogTicksStayUniqueAndFormatCompactCarriesRounding() {
    // CORE-08: sub-decade log ticks preserve linear precision so labels stay unique.
    let tight = AxisTicks.ticks(for: log10(100.1)...log10(100.5), scale: .logarithmic, length: 400)
    let labels = tight.compactMap(\.label)
    #expect(labels.count >= 3)
    #expect(Set(labels).count == labels.count)

    let tiny = AxisTicks.ticks(for: log10(1.001e-5)...log10(1.005e-5), scale: .logarithmic, length: 400)
    let tinyLabels = tiny.compactMap(\.label)
    #expect(tinyLabels.count >= 3)
    #expect(Set(tinyLabels).count == tinyLabels.count)

    // Mantissa carry: 9.999e-4 rounds to 1e-3, never 10e-4.
    #expect(AxisTicks.formatCompact(9.999e-4) == "1e-3")
    #expect(AxisTicks.formatCompact(9.999e-5) == "1e-4")
    #expect(AxisTicks.formatCompact(999_999) == "1M")
}

@Test func mieDistributionConverterValidatesWeightsAndDiametersBeforeZeroShortCircuit() {
    // CORE-09
    let mie = MieDistributionConverter.polystyreneInWater
    #expect(throws: DistributionConversionError.invalidWeight(index: 0)) {
        try mie.convert(DistributionSeries(id: "a", name: "A", diametersNanometers: [100, 200], intensityPercent: [.nan, 0]), to: .volume)
    }
    #expect(throws: DistributionConversionError.invalidWeight(index: 0)) {
        try mie.convert(DistributionSeries(id: "b", name: "B", diametersNanometers: [100, 200], intensityPercent: [-5, 0]), to: .number)
    }
    #expect(throws: DistributionConversionError.invalidDiameter(index: 0)) {
        try mie.convert(DistributionSeries(id: "c", name: "C", diametersNanometers: [0, 200], intensityPercent: [0, 0]), to: .volume)
    }
}

@Test func automaticYIncludesOuterHalfOfFirstAndLastBars() throws {
    // CORE-14: bars at x = [0, 10, 20] span [-5, 5], [5, 15], [15, 25].
    let series = PlotSeries(id: "s", name: "S", points: [PlotPoint(x: 0, y: 42), PlotPoint(x: 10, y: 100), PlotPoint(x: 20, y: 17)], style: SeriesStyle(mark: .bars))
    let plot = PreparedPlot(PlotModel(title: "", xLabel: "", yLabel: "", xScale: .linear, yScale: .linear, series: [series]))
    #expect(try #require(plot.yExtent(inAxisX: -4 ... -1)) == 42...42)
    #expect(try #require(plot.yExtent(inAxisX: 21...24)) == 17...17)
    #expect(plot.yExtent(inAxisX: -10 ... -6) == nil)
    #expect(plot.yExtent(inAxisX: 26...30) == nil)
}
