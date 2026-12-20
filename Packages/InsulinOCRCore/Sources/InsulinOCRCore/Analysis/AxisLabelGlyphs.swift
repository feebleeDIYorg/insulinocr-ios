import Foundation

/// Vision confuses the single-digit axis labels "6" and "9": a two-label
/// glucose axis with 6 read as 9 fits a perfect line and halves every glucose
/// value's distance from 3 mmol/L. The two glyphs differ in one measurable
/// place: the closed loop of a 6 sits in the lower half, that of a 9 in the
/// upper half.
extension OCRLayoutDetector {
    /// 6 or 9 by the position of the glyph's enclosed loop; nil when the
    /// crop holds no loop or its centre lies near the middle.
    static func sixOrNine(image: OCRPixelImage, box: OCRNormalizedRect) -> Double? {
        let tight = image.pixelRect(for: box)
        let x0 = max(0, tight.x - 2), y0 = max(0, tight.y - 2)
        let x1 = min(image.width, tight.maxX + 2), y1 = min(image.height, tight.maxY + 2)
        let width = x1 - x0, height = y1 - y0
        guard width >= 5, height >= 8 else { return nil }

        // Axis labels are grey on white; antialiased edges stay above 200.
        var ink = [Bool](repeating: false, count: width * height)
        var inkTop = height, inkBottom = -1
        for y in 0..<height {
            for x in 0..<width {
                let c = image[x0 + x, y0 + y]
                if (Int(c.red) + Int(c.green) + Int(c.blue)) / 3 < 200 {
                    ink[y * width + x] = true
                    inkTop = min(inkTop, y); inkBottom = max(inkBottom, y)
                }
            }
        }
        guard inkBottom - inkTop >= 6 else { return nil }

        // Background reachable from the crop border is outside the glyph;
        // the rest is enclosed by it.
        var outside = [Bool](repeating: false, count: width * height)
        var queue: [Int] = []
        for x in 0..<width { queue += [x, (height - 1) * width + x] }
        for y in 0..<height { queue += [y * width, y * width + width - 1] }
        queue = queue.filter { !ink[$0] }
        for index in queue { outside[index] = true }
        var head = 0
        while head < queue.count {
            let index = queue[head]; head += 1
            let x = index % width, y = index / width
            for (nx, ny) in [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)]
            where (0..<width).contains(nx) && (0..<height).contains(ny) {
                let next = ny * width + nx
                if !ink[next] && !outside[next] { outside[next] = true; queue.append(next) }
            }
        }
        var enclosedRows = 0, enclosedCount = 0
        for index in 0..<(width * height) where !ink[index] && !outside[index] {
            enclosedRows += index / width; enclosedCount += 1
        }
        // A loop smaller than this is a closed antialiasing pocket.
        guard enclosedCount >= max(4, (inkBottom - inkTop) / 2) else { return nil }
        let centre = Double(enclosedRows) / Double(enclosedCount)
        let relative = (centre - Double(inkTop)) / Double(inkBottom - inkTop)
        if relative > 0.55 { return 6 }
        if relative < 0.45 { return 9 }
        return nil
    }

    /// Checks every anchor read as a lone "6" or "9" against its glyph. A
    /// contradicted reading takes the glyph's value; an anchor whose glyph
    /// shows neither is dropped, so the axis stays uncalibrated rather than
    /// fitted to a guess. Returns the anchors and the number of corrections.
    static func verifiedSixNineAnchors(
        _ anchors: [OCRNumericAnchor], observations: [OCRRawTextObservation], image: OCRPixelImage
    ) -> (anchors: [OCRNumericAnchor], corrected: Int) {
        var corrected = 0
        let checked = anchors.compactMap { anchor -> OCRNumericAnchor? in
            guard anchor.value == 6 || anchor.value == 9,
                  let observation = observations.first(where: { $0.id == anchor.observationID }),
                  observation.bestCandidate?.text.trimmingCharacters(in: .whitespaces).count == 1 else {
                return anchor
            }
            guard let glyph = sixOrNine(image: image, box: observation.boundingBox) else { return nil }
            if glyph != anchor.value { corrected += 1 }
            return OCRNumericAnchor(coordinate: anchor.coordinate, value: glyph, observationID: anchor.observationID)
        }
        return (checked, corrected)
    }
}

/// CamAPS marks the glucose axis with a short tick for every 1 mmol/L and a
/// longer one at each label, on every scale (labels 3, 6, … or 5, 10, …).
/// The tick pitch therefore checks the label calibration independently of
/// OCR: a two-label axis with one misread label still fits a perfect line,
/// but no longer one tick per 1 mmol/L.
extension OCRLayoutDetector {
    /// Median vertical distance in pixels between ticks outside the right
    /// plot border, or nil when fewer than four ticks are found.
    static func glucoseTickPitch(image: OCRPixelImage, frame: OCRNormalizedRect) -> Double? {
        let bounds = image.pixelRect(for: frame)
        // Short ticks reach about 0.003 of the width past the border; the
        // labels start much further out.
        let first = bounds.maxX + 1
        let last = min(image.width - 1, bounds.maxX + max(4, image.width * 2 / 1_000))
        guard last >= first else { return nil }
        let span = last - first + 1
        var rows: [Int] = []
        for y in max(0, bounds.y - 4)..<min(image.height, bounds.maxY + 4) {
            var grey = 0
            for x in first...last {
                let c = image[x, y]
                if (100...200).contains(Int(c.red)), abs(Int(c.red) - Int(c.green)) <= 8,
                   abs(Int(c.red) - Int(c.blue)) <= 8 { grey += 1 }
            }
            if grey * 5 >= span * 4 { rows.append(y) }
        }
        var centres: [Double] = []
        var group: [Int] = []
        for row in rows {
            if let previous = group.last, row - previous > 1 {
                centres.append(Double(group.reduce(0, +)) / Double(group.count)); group = []
            }
            group.append(row)
        }
        if !group.isEmpty { centres.append(Double(group.reduce(0, +)) / Double(group.count)) }
        guard centres.count >= 4 else { return nil }
        let spacings = zip(centres.dropFirst(), centres).map { $0 - $1 }.sorted()
        return spacings[spacings.count / 2]
    }

    /// Whether the calibration gives about 1 mmol/L per tick (within 15 %).
    /// Without a measurable tick pitch there is no evidence either way.
    static func glucoseCalibrationMatchesTicks(
        _ calibration: OCRAxisCalibration, tickPitch: Double?, imageHeight: Int
    ) -> Bool {
        guard let tickPitch else { return true }
        let perTick = abs(calibration.slope) * tickPitch / Double(imageHeight)
        return abs(perTick - 1) <= 0.15
    }
}
