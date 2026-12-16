import Testing
@testable import DLSPlot

@Test func correlogramUsesALogarithmicDelayAxis() {
    let plot = PlotBuilder.correlogram(
        name: "REC1",
        delaySeconds: [1e-6, 2e-6],
        g2MinusOne: [0.9, 0.4]
    )
    #expect(plot.xScale == .logarithmic)
    #expect(plot.yScale == .linear)
    #expect(plot.series.count == 1)
    #expect(plot.series[0].points.count == 2)
    #expect(plot.series[0].points[0] == PlotPoint(x: 1e-6, y: 0.9))
}

@Test func distributionKeepsPairedBinsOnly() {
    let plot = PlotBuilder.distribution(
        name: "intensity",
        diametersNanometers: [10, 100],
        percents: [20],
        yLabel: "Intensity (%)"
    )
    #expect(plot.xScale == .logarithmic)
    #expect(plot.series[0].points.count == 1)
    #expect(plot.yLabel == "Intensity (%)")
}

@Test func scalingXMovesDataMarkersAndBandsAndRelabels() {
    let plot = PlotModel(
        title: "Intensity (%)",
        xLabel: "Size (d.nm)",
        yLabel: "Intensity (%)",
        xScale: .logarithmic,
        yScale: .linear,
        series: [PlotSeries(id: "a", name: "a", points: [PlotPoint(x: 100, y: 5), PlotPoint(x: 1000, y: 2)])],
        markers: [PlotMarker(id: "D50", x: 150, label: "D50 0.1500")],
        bands: [PlotBand(id: "b", lower: 10, upper: 20)]
    )
    let scaled = plot.scalingX(by: 1e-3, xLabel: "Size (d.µm)")
    #expect(scaled.xLabel == "Size (d.µm)")
    #expect(scaled.series[0].points.map(\.x) == [100 * 1e-3, 1000 * 1e-3])
    #expect(scaled.series[0].points.map(\.y) == [5, 2])
    #expect(scaled.markers[0].x == 150 * 1e-3)
    #expect(scaled.markers[0].label == "D50 0.1500")
    #expect(scaled.bands[0].lower == 10 * 1e-3)
    #expect(scaled.bands[0].upper == 20 * 1e-3)
    // A factor of 1 changes only the label.
    #expect(plot.scalingX(by: 1, xLabel: "Size (d.nm)") == plot)
}
