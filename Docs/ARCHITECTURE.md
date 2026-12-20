# Architecture

## Principles

1. A screenshot creates exactly one case.
2. The capture timestamp is the case's immutable clinical reference time unless
   the user explicitly corrects it. Reopening a case never advances its result.
3. SwiftData is the local source of truth and is configured without automatic
   CloudKit. Cloud sync is an explicit, separate mirror.
4. Raw evidence and every analysis/computation run are immutable. User changes
   are correction revisions, not destructive edits.
5. Critical uncertainty is fail-closed. A result can be incomplete; it cannot
   silently become a numerical zero or a best guess.
6. Screenshot bytes and diagnostic assets are protected files referenced by
   SHA-256, not large SwiftData blobs.

## Targets and boundaries

- `InsulinOCR`: SwiftUI features, SwiftData models, repository adapters, import
  consumption, local file store, export orchestration, and opt-in CloudKit sync.
- `InsulinOCRShareExtension`: accepts exactly one image, preserves its original
  bytes, and atomically places an image and import manifest in the App Group.
  It performs no OCR.
- `InsulinOCRCore`: `Sendable` domain values, deterministic correction reducer,
  Vision analysis, activity calculations, and export representations.
- Unit, integration, and UI test targets keep numerical, persistence, and full
  user-flow tests independent.

Expensive or stateful work crosses explicit actor boundaries:

- `AnalysisEngine` for Vision and pixel analysis
- `AssetStore` for protected atomic file operations
- `CaseExporter` for archive assembly and checksums
- `CloudSyncService` for CKSyncEngine state

The user interface stays on `MainActor`; core values are immutable and
`Sendable` across those boundaries.

## Import lifecycle

1. The extension validates one `NSItemProvider` image.
2. It loads the original representation without re-encoding when possible.
3. It computes the hash and extracts capture metadata.
4. Image and manifest are written to a temporary App Group directory.
5. A directory rename atomically publishes the queue item.
6. When the main app becomes active, `ImportQueue` consumes items idempotently.
7. The app copies the bytes to protected Application Support storage, inserts a
   pending `CaseRecord`, and starts analysis outside the extension process.
8. A failure records an explicit failed run. Retry creates another run.

Duplicate original bytes are identified by SHA-256 before a second case is
created. Malformed or partial queue entries are quarantined, never interpreted.

## Persistence model

- `CaseRecord`: capture time/source/time zone, status, active immutable run IDs,
  selected correction revision, sync state, and tombstone state.
- `ScreenshotAsset`: protected relative path, UTI, byte count, dimensions,
  SHA-256, and layout profile.
- `AnalysisRun`: algorithm/Vision versions, plot geometry, OCR candidates,
  calibration, observations, confidence components, warnings, and errors.
- `CorrectionRevision`: ordered add/update/delete overlays against observation
  IDs, with author/device metadata and parent revision.
- `ComputationRun`: exact effective-data revision, reference time, model version,
  DIA, peak, carbohydrate parameters, and fail-closed results.
- `SimulationScenario`: its own insulin/carbohydrate events and basis computation
  reference. Simulated events never enter corrected therapy data.

Global settings apply to new computation runs. They never rewrite history.

## Analysis pipeline

```text
layout validation
  -> plot frame and current-data edge
  -> region-specific Vision OCR
  -> time/basal/glucose axis calibration
  -> dashed-blue removal and solid basal path
  -> glucose centers or dense path
  -> event-stem geometry then single-pill OCR
  -> quality gates
  -> immutable AnalysisRun
```

Full-image text may corroborate a pill only when its complete bounding box
belongs to exactly one complete event stem and covers that stem horizontally.
Merged multi-pill text, shared evidence and conflicting amounts remain unknown;
the confidence threshold is unchanged. All contributing observation IDs remain
in provenance.

Since native analysis 1.12.0 a pill whose text Vision reads only at its lowest
confidence level (0.3, below the 0.35 threshold) can still supply an amount when
at least two of the three recognition passes (pill crop, uniquely owned
full-image text, enhanced pill crop) read something and every candidate of every
pass parses to the same amount and kind. One deviating, unreadable or weaker
candidate keeps the amount unknown; the event's provenance note records the
corroborated acceptance. The passes share the same pixels and recognizer, so
this is agreement, not independent proof. The rule was motivated by a single
private screenshot and is not validated on a corpus (gate E4 stays open).

Native analysis 1.13.0 adds three fail-closed refinements. A clock label that
starts exactly on the chart's left edge is clipped by CamAPS and is no time
anchor (a cut "00:00" was read as a confident "10:00"). A pill crossing the
capture boundary is read only with a measured closed outline
([CAPTURE_BOUNDARY.md](CAPTURE_BOUNDARY.md)). When two stems on the same label
row are close enough for their pills to overlap, text touching the edge of the
split crop is discarded and low-confidence corroboration is disabled: a split
crop can cut a leading digit, and passes over the same cut pixels would agree
on the wrong amount. Such events stay unknown until reviewed.

Native analysis 1.14.0 classifies an event by its label row. CamAPS FX draws
neutral stems, so stem colour says nothing on real screenshots; bolus pills sit
on the upper label row and carbohydrate pills on the lower one. A stem without
therapy colour that ends in the upper row is a bolus, one ending in the lower
row a carbohydrate entry (`testNeutralStemKindFollowsItsLabelRow`). By the
owner's decision the unit is redundant once the kind is known ("4.8" in the
upper row is 4.8 IE). Since 1.15.0 a unit-less number is accepted only when
the pill's own ink confirms the reading is complete, independent of text
recognition: the pill outline is measured closed, its ink splits into glyphs
with exactly one space, the glyphs after the space have the shape of the
expected unit (one wide glyph for "g", a narrow and a wide one for "IE"), and
the reading has exactly as many digits and decimal separators as the glyphs
before the space (`testLabelGlyphShapeIsMeasuredFromInk`). "46 g" read as "4"
or "4 g" read as "49" therefore stays unknown, as does any label whose ink is
merged, split, overlapped or cut. A reading that carries its unit is accepted
as before. A confidently read unit of the other kind remains a contradiction:
kind and amount stay unknown (`testUnitOfTheOtherKindContradictsTheLabelRow`).
The glyph widths were set on the private screenshots seen so far and are not
validated on a corpus.

Native analysis 1.16.0 reads the pill drawn in front of an overlapping
neighbour. A pill is centred on its stem; where two pills overlap, their flat
rows merge, so a span whose centre is off the stem is no longer a measurement.
The front pill is then found as the one span symmetric about its stem with an
outline arc at three heights on both sides
(`testFrontPillOfAnOverlappingPairIsMeasuredAndTheHiddenOneIsNot`). Its label
is read from the part between the arcs, which only its own text can occupy.
The pill behind has a hidden arc, is not measurable and keeps the earlier
split-crop rules. A measured stand-alone pill next to a neighbour is read from
its own outline as well instead of a crop split between the stems. An unreadable amount now
withholds only its own category instead of both. The row rule is a layout
assumption taken from the owner and the screenshots seen so far, not from
CamAPS documentation; a coloured stem, as in the synthetic fixtures, keeps
precedence over the row.

Native analysis 1.17.0 detects the capture marker inside a yellow-tinted
period of the history. CamAPS can tint part of the chart yellow; a marker there
has light yellow on its left and the tint shows through the grey future panel
on its right. The detector required neutral colours on both sides, missed the
marker, and time-anchor alignment could then snap a nearby hour label onto the
marker instead of its gridline (a screenshot at 23:59 failed with a 1.24 minute
residual). Both sides now accept the neutral-or-yellow colours already used for
the future panel; the rule itself stays neutral, and a gridline inside the
yellow period is still rejected because its right side is light yellow, not
panel (`testMarkerOnYellowHistoryIsDetectedAndKeepsTimeAnchorOnGridline`,
`testGridlineInsideYellowHistoryIsNotCaptureMarker`). The colours come from one
private screenshot and are not validated on a corpus.

Native analysis 1.18.0 fixes the same screenshot on device. CamAPS screenshots
are Display P3; the analysis draws them into an sRGB buffer, where the yellow
tint gains red over green. The target-range band left of the marker turns from
(239,232,206) into (241,232,203), exceeding the neutral `|r − g| ≤ 8`, and 1.17.0
still missed the marker on device with the identical 1.24 minute residual. The
1.17.0 test used the raw P3 values and passed. The marker's side colours now
allow red to lead green by up to 14, and the test fixture uses the sRGB values
the device sees, including the band. Fixtures for colour thresholds should be
taken from the converted analysis buffer, not from the file's raw pixels.

Native analysis 1.19.0 addresses one private reference screenshot (16 Dec
2026, 11.6 visible hours) with five independent fixes:

- **Open glucose circles.** CamAPS draws some readings as open circles. In
  window mode a reading is a vertical dark cross-section of at least a marker
  diameter, which a three-pixel ring never has; 17 of 139 readings, including the
  highest values, were missing. The window mask now fills background that
  reaches neither the top nor the bottom of the plot and is thinner than a
  marker in every column, which covers overlapping rings (one shared thin
  interior) and a ring cut by the capture boundary
  (`testOverlappingOpenMarkersOnARisingTraceAreObservedInWindowMode`,
  `testOnlyThinEnclosedBackgroundIsFilled`). Which readings CamAPS draws open
  is not documented; the circles in that screenshot lie above 10 mmol/l.
- **Labels cut at the left border.** CamAPS cuts the pill of an event just
  after the left border of the scrolled chart. A pill showing "5 g" was read
  as a confirmed 15 g from the sliver of its hidden first digit. A pill
  estimated to cross either edge is now read only when its outline is
  measured closed (`testPillCutAtThePlotsLeftBorderIsNeverMeasured`).
- **Readings boxed past the label crop.** Vision boxes text a pixel or two
  wider than its ink, so a second pass over a front pill was rejected for
  touching the crop although the label starts a third of the pill height
  inside. Readings are now checked against the pill minus its arc zones, a
  tenth of the height at each end, which is as far as a neighbour's glyphs
  reach into the rectangle.
- **Bolus stems behind an earlier front pill.** CamAPS paints later events
  over earlier ones. When an earlier neighbour's carbohydrate pill is measured
  in front and covers a bolus stem's column, a carbohydrate pill of that later
  bolus would have hidden its arc, so the stem's lower part is not a second
  event (`testBolusStemBehindAnEarlierFrontPillIsNotASecondLowerEvent`). A
  front pill of a later neighbour proves nothing and the stem stays for review.
- **Basal zero.** A suspended plateau ends one pixel above the fitted zero
  where it meets the frame and read as 0.008 U/h. A rate within one pixel of
  zero is below the chart's resolution and is now zero.

Labels that stay unknown because they are cut or covered show the visible
rest of their text in the correction card as reading help only
(`PartialReadingHint`); it is never used as an amount. The pixel rules were
checked on the decoded file pixels of that one screenshot, not on the
device's sRGB buffer or a corpus; the Vision-dependent parts were not run
outside the iOS build.

Native analysis 1.20.0 counts basal hidden under glucose markers as occluded,
not missing. CamAPS draws glucose markers over the basal stroke; where the rate
runs at the height of the glucose trace, one or two markers hide it completely
for about two CGM minutes each. A private reference screenshot (28 Nov 2026,
Ease-off period) reached 97.4 % basal coverage for that reason alone: two pairs
of filled markers over a 1.5 U/h plateau and an open circle over the end of a
3.0 U/h peak, which happened to lie on the edge of the yellow period. The
yellow tint itself does not affect basal colour classification. Glucose is now
extracted first and its marker boxes go to the basal extractor, which bridges a
gap only when every hidden column lies under at most two markers at the hidden
level and the visible path fixes the value: the same level on both sides
(within 2.5 px), or a visible step stroke right beside the gap, whose plateau
then continues up to that stroke. A column is such a stroke when its blue run,
spanning breaks of a few pixels where target-range lines cross it, covers most
of the level difference. A level change hidden under a marker stays a
gap, and nothing is bridged when more than 3 % of the columns would be. The
first columns up to one stroke width at the left border are frame, not missing
history. Bridged intervals carry a provenance note, and the number of bridged
columns is reported as `occludedBasalColumns` (`BasalOcclusionTests`). A brief
rate change wholly hidden under one marker cannot be seen; over about two
minutes even a 3 U/h difference amounts to roughly 0.1 U.

Native analysis 1.21.0 checks single-digit axis labels read as "6" or "9"
against their glyph. On a private screenshot (20 Dec 2026) Vision read the
glucose label 6 as 9 with confidence 0.5, and the full-image pass missed the
label. With only the labels 3 and 6 on the axis, two anchors always fit a
perfect line, so the misreading passed calibration and every glucose value
lay twice as far from 3 mmol/L as shown. The closed loop of a 6 lies in the
lower half of the glyph, that of a 9 in the upper half: a contradicted reading
takes the glyph's value, and a label whose glyph shows neither is dropped, so
the axis stays uncalibrated rather than fitted to a guess. Corrections are
counted as `correctedAxisLabels`. Readings of one label from several OCR
passes that disagree on its value now leave that label out instead of letting
the first decide (`AxisLabelGlyphTests`).

Native analysis 1.22.0 checks the glucose label calibration against the axis
ticks. CamAPS draws a short tick for every 1 mmol/L and a longer one at each
label, on every scale seen so far (labels 3, 6, … and 5, 10, …). The median
spacing of the ticks just outside the right plot border gives pixels per
1 mmol/L independently of OCR; a calibration that implies more than 15 % away
from 1 mmol/L per tick is discarded, and glucose keeps its geometry without
numeric values, as for any uncalibrated axis. On the two private reference
screenshots the correct calibrations give 1.00 and 1.01 mmol/L per tick; the
label 6 misread as 9 gives 2.01. With fewer than four ticks there is no
evidence either way and the labels decide alone. The pitch and the outcome are
reported as `glucoseTickPitch` and `glucoseTicksContradictLabels`
(`GlucoseTickTests`). The analysis reads mmol/L axes only.

Known landscape layouts from 1 to 48 hours are supported. Unknown layouts are
rejected as `unsupportedLayout`. A fully visible event stem with an uncertain
amount becomes `amountUnknown` and blocks the relevant IOB or COB component.

## Cloud mirror

The local SwiftData store never points at CloudKit. After opt-in, CKSyncEngine
mirrors complete cases into a private custom zone:

- screenshot and diagnostic images as `CKAsset`
- immutable versioned JSON runs as compressed assets
- a small case record containing metadata and active pointers
- deletions as tombstones

Immutable runs merge by ID. Concurrent corrections to the same observation are
retained as a conflict and set `needsReview`. A CloudKit outage never makes the
local case unavailable. Disabling sync stops mirroring but does not delete local
data.

## Security and privacy

- `NSFileProtectionComplete` protects screenshot and archive-related storage.
- No analytics, tracking, advertising, or third-party crash SDK is present.
- No real health data enters source control or GitHub artifacts/logs.
- QA archives are user-initiated and explicitly contain sensitive source data.
- App Group, CloudKit, and signing entitlements are limited to their stated use.

## Failed analysis attempts

A versioned `OCRFailedAnalysis` retains request identity, requested capture metadata,
algorithm/Vision versions, failure code/message and all OCR candidates observed
before failure. The actor captures this value before releasing its synchronous
pipeline; production callers never fetch a shared diagnostic buffer after a
separate failed await. The original throwing engine API remains compatible.

Failed attempts use the same immutable run storage and opaque CloudKit transport
as successful runs. They have no fabricated calibration or therapy observations,
clear active computation/correction pointers, and cannot enable correction or
recomputation as if they had a valid domain model. The original image stays intact;
the diagnostic overlay contains measured OCR boxes only.

CaseArchive v1 includes the opaque run, an explicit `analysis/failures/<id>.json`
record and its native raw observations in `analysis/raw-ocr/<id>.json`. Readers
identify the failed envelope by its `failure` field and versioned schema; those
raw observations include region and ranked candidates. No calibration file is
invented for an uncalibrated attempt. Older successful envelopes remain readable.
The CLI additionally writes a local `failed-analysis.json` sidecar on rejection.

## Alternate event-pill recognition

Native analysis 1.9 retries an unknown event quantity using a bounded, threefold
nearest-neighbour enlargement of a fixed binary luminance image. The original
crop and all candidates remain intact. `OCRRawTextObservation.preprocessing`
records the exact versioned preparation; its absence is compatible with older
cases. Crops exceeding the preparation memory bound skip the alternate pass.

Only complete geometrically isolated stems are retried. Alternate text touching
the integer crop boundary cannot supply a quantity; rejected observations remain
available for QA. Accepted candidates join the original evidence and use the same
quantity parser and confidence threshold (see the 1.12.0 corroboration rule
above for the low-confidence fallback). Conflicting recognized quantities stay
unknown. This does not change basal extraction, clock validation, activity models
or completeness gates. Real-image/device release acceptance remains separate.
