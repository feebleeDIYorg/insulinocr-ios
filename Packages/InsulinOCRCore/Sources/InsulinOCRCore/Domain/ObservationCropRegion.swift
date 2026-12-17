import Foundation

/// Screenshot region to show while a person reviews one observation.
///
/// Presentation geometry only: it never feeds extraction or calculation.
public enum ObservationCropRegion {
    /// An event observation is located by its stem; the label pill sits
    /// directly above the stem top and can overlap a neighbouring pill.
    static let eventHalfWidth = 0.07
    static let eventAboveStemTop = 0.065
    static let eventBelowStemTop = 0.035
    /// Context kept around basal and glucose geometry.
    static let horizontalMargin = 0.04
    static let verticalMargin = 0.06

    /// Returns nil when the observation has no measured geometry, as for a
    /// manually added data point.
    public static func region(
        for kind: ObservationKind, boundingBox box: NormalizedBoundingBox
    ) -> NormalizedBoundingBox? {
        guard box.isValid, box.width > 0, box.height > 0 else { return nil }
        let minX, maxX, minY, maxY: Double
        switch kind {
        case .bolus, .carbohydrate, .eventStem:
            let centre = box.x + box.width / 2
            minX = centre - eventHalfWidth
            maxX = centre + eventHalfWidth
            minY = box.y - eventAboveStemTop
            maxY = box.y + eventBelowStemTop
        case .basalRate, .glucose:
            minX = box.x - horizontalMargin
            maxX = box.x + box.width + horizontalMargin
            minY = box.y - verticalMargin
            maxY = box.y + box.height + verticalMargin
        }
        let x = max(0, minX), y = max(0, minY)
        let width = min(1, maxX) - x, height = min(1, maxY) - y
        guard width > 0, height > 0 else { return nil }
        return NormalizedBoundingBox(x: x, y: y, width: width, height: height)
    }

    /// The observation's own box expressed in the coordinates of `region`,
    /// clipped to it, for marking the reviewed signal inside the crop.
    public static func highlight(
        of box: NormalizedBoundingBox, in region: NormalizedBoundingBox
    ) -> NormalizedBoundingBox? {
        guard region.width > 0, region.height > 0 else { return nil }
        let minX = max(box.x, region.x), maxX = min(box.x + box.width, region.x + region.width)
        let minY = max(box.y, region.y), maxY = min(box.y + box.height, region.y + region.height)
        guard maxX > minX, maxY > minY else { return nil }
        return NormalizedBoundingBox(
            x: (minX - region.x) / region.width, y: (minY - region.y) / region.height,
            width: (maxX - minX) / region.width, height: (maxY - minY) / region.height)
    }
}

/// Where a time interval without any observation lies in the screenshot, so
/// a basal gap can be shown like a recognized signal during review.
///
/// Presentation geometry only: it never feeds extraction or calculation.
public enum ScreenshotTimeSpan {
    /// The plot column of `interval` at full plot height, or nil when the
    /// run has no measured observation to scale the time axis with.
    ///
    /// The calibration fixes the plot's left edge at `timeStart`. The scale
    /// is fitted through that point to the measured observations: each
    /// basal segment's box edges with its start and end, each glucose
    /// marker's centre with its time.
    public static func box(
        for interval: DateInterval, calibration: AxisCalibration, observations: [RawObservation]
    ) -> NormalizedBoundingBox? {
        let plot = calibration.plotBounds
        guard plot.isValid, plot.width > 0, plot.height > 0 else { return nil }
        var anchors: [(x: Double, date: Date)] = []
        for observation in observations where observation.provenance != .userCorrection {
            let box = observation.boundingBox
            guard box.isValid, box.width > 0 || box.height > 0 else { continue }
            switch observation.kind {
            case .basalRate:
                anchors.append((box.x, observation.startDate))
                if let end = observation.endDate { anchors.append((box.x + box.width, end)) }
            case .glucose:
                anchors.append((box.x + box.width / 2, observation.startDate))
            case .bolus, .carbohydrate, .eventStem:
                continue
            }
        }
        // Seconds per normalized x, least squares through the left edge.
        var products = 0.0, squares = 0.0
        for anchor in anchors {
            let dx = anchor.x - plot.x
            guard dx > 1e-6 else { continue }
            products += dx * anchor.date.timeIntervalSince(calibration.timeStart)
            squares += dx * dx
        }
        guard squares > 0 else { return nil }
        let secondsPerX = products / squares
        guard secondsPerX.isFinite, secondsPerX > 0 else { return nil }
        func x(_ date: Date) -> Double {
            min(plot.x + plot.width, max(plot.x, plot.x + date.timeIntervalSince(calibration.timeStart) / secondsPerX))
        }
        let left = x(interval.start), right = x(interval.end)
        guard right > left else { return nil }
        let result = NormalizedBoundingBox(x: left, y: plot.y, width: right - left, height: plot.height)
        return result.isValid ? result : nil
    }
}
