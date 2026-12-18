import InsulinOCRCore
import SwiftUI

struct CaseDetailView: View {
    @Bindable var appModel: AppModel
    @Bindable var library: CaseLibraryStore
    let record: CaseEntity

    @State private var canCorrectAnalysis = false
    @State private var presentation: StoredCasePresentation?
    @State private var presentedSheet: PresentedSheet?
    @State private var exportURL: URL?
    @State private var exportError: String?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 22) {
                caseHeader
                metrics
                analysisContent
                provenanceFooter
            }
            .frame(maxWidth: 980, alignment: .leading)
            .padding()
        }
        .navigationTitle(record.title)
        // The header shows the full capture time; a large title would repeat it.
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { detailToolbar }
        .task(id: record.activeComputationRunID) { loadPresentation() }
        .task(id: record.activeAnalysisRunID) { loadAnalysisAvailability() }
        .sheet(item: $presentedSheet) { sheet in
            switch sheet {
            case .captureTime:
                CaptureTimeEditor(record: record, library: library, appModel: appModel)
            case .correction:
                CorrectionEditorView(record: record, library: library, appModel: appModel)
            case .simulation:
                SimulationView(record: record, library: library, settings: appModel.settings)
            case .settings:
                SettingsView(appModel: appModel, settings: appModel.settings)
            }
        }
        .sheet(item: $exportURL) { url in
            ShareSheet(items: [url])
        }
        .alert(
            "Export fehlgeschlagen",
            isPresented: Binding(
                get: { exportError != nil },
                set: { if !$0 { exportError = nil } }
            )
        ) {
            Button("OK") { exportError = nil }
        } message: {
            Text(exportError ?? "")
        }
    }

    private var caseHeader: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(record.captureTime, format: .dateTime.day().month().year().hour().minute())
                    .font(.title3.monospacedDigit().weight(.semibold))
                Spacer()
                StatusBadge(status: record.status)
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Label(captureTimeSourceShort, systemImage: record.captureTimeSource == .importTime
                      ? "exclamationmark.triangle.fill" : "clock")
                    .font(.footnote)
                    .foregroundStyle(record.captureTimeSource == .importTime ? Color.orange : Color.secondary)
                    .accessibilityLabel(Text(captureTimeExplanation))
                    .accessibilityIdentifier("case.captureTimeSource")
                Spacer(minLength: 4)
                Button("Ändern") {
                    presentedSheet = .captureTime
                }
                .font(.footnote.weight(.semibold))
                .disabled(record.status == .analyzing)
                .accessibilityLabel(Text("Aufnahmezeit prüfen"))
                .accessibilityIdentifier("case.captureTimeReview")
            }
            if let reason = record.reviewReason {
                ReviewBanner(reason: reason, canCorrect: canCorrectAnalysis && record.status != .analyzing) {
                    presentedSheet = .correction
                }
            }
            DisclosureGroup("Was bedeutet das?") {
                VStack(alignment: .leading, spacing: 8) {
                    Text(captureTimeExplanation)
                    if record.reviewReason != nil {
                        Text("Der Case ist gespeichert. Gesperrt bleiben nur Werte, deren Daten noch unvollständig sind. Prüfe zuerst den Aufnahmezeitpunkt und die Zeitbeschriftungen. Bei fehlenden Basalabschnitten braucht die App einen vollständig sichtbaren Verlauf; eine nicht erkannte Menge lässt sich in „Korrigieren“ prüfen.")
                    }
                    Text("Der Case bleibt auf diesen Zeitpunkt eingefroren. Späteres Öffnen verändert IOB und COB nicht.")
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 6)
            }
            .font(.footnote)
        }
    }

    private var captureTimeSourceShort: LocalizedStringResource {
        switch record.captureTimeSource {
        case .imageMetadata: "Zeit aus Bildmetadaten"
        case .fileMetadata: "Zeit aus Dateimetadaten"
        case .importTime: "Aufnahmezeit unbekannt – Importzeit"
        case .userCorrection: "Zeit von dir bestätigt"
        }
    }

    private var captureTimeExplanation: String {
        switch record.captureTimeSource {
        case .imageMetadata: "Zeitquelle: Bildmetadaten. Bitte bei abweichenden Zeitbeschriftungen prüfen."
        case .fileMetadata: "Zeitquelle: Dateimetadaten. Diese Zeit kann vom tatsächlichen Screenshot-Zeitpunkt abweichen."
        case .importTime: "Aufnahmezeit unbekannt: Es wird die Importzeit verwendet. Bitte den tatsächlichen Screenshot-Zeitpunkt prüfen."
        case .userCorrection: "Zeitquelle: von dir bestätigter Aufnahmezeitpunkt."
        }
    }

    private var metrics: some View {
        let fallback = presentation?.unavailableReasons.first
            ?? (record.status == .complete ? nil : "Kritische Daten sind noch nicht vollständig bestätigt.")
        // Only incomplete categories are withheld. The numbers must belong to
        // the run that set the case status, not to a superseded or failed one.
        let values = presentationMatchesStatus ? presentation?.metrics : nil
        let reasons = presentation?.metricUnavailableReasons
        func metric(_ title: LocalizedStringResource, _ value: Double?, _ reason: String?,
                    unit: String, digits: Int, tint: Color) -> MetricValue {
            MetricValue(title: title, value: value, unit: unit, fractionDigits: digits, tint: tint,
                        unavailableReason: value == nil ? (reason ?? fallback) : nil)
        }
        return MetricSummaryCard(
            total: metric("Gesamt IOB", values?.totalIOB, reasons?.totalIOB, unit: "IE", digits: 2, tint: .purple),
            basal: metric("Basal IOB", values?.basalIOB, reasons?.basalIOB, unit: "IE", digits: 2, tint: .blue),
            bolus: metric("Bolus IOB", values?.bolusIOB, reasons?.bolusIOB, unit: "IE", digits: 2, tint: .indigo),
            // Whole grams: the screenshot carries no finer carbohydrate amounts.
            carbohydrates: metric("Aktive KH", values?.activeCarbohydrates, reasons?.activeCarbohydrates,
                                  unit: "g", digits: 0, tint: .orange)
        )
    }

    private var presentationMatchesStatus: Bool {
        guard let presentation else { return false }
        switch record.status {
        case .complete: return presentation.isComplete
        case .needsReview:
            return !presentation.isComplete && record.reviewReason == presentation.unavailableReasons.first
        default: return false
        }
    }

    @ViewBuilder
    private var analysisContent: some View {
        if let presentation {
            TherapyCharts(
                presentation: presentation,
                activityIsAvailable: presentation.isComplete && record.status == .complete,
                glucoseUnit: appModel.settings.glucoseUnit
            )
        } else {
            ContentUnavailableView {
                Label("Noch kein vollständiger Rechenlauf", systemImage: "waveform.badge.magnifyingglass")
            } description: {
                Text("Die Analyse läuft lokal. Bei unsicheren kritischen Werten bleibt das numerische Resultat gesperrt.")
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 40)
        }
    }

    private var provenanceFooter: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Experimentelle Schätzung – keine Dosierungsempfehlung")
                .font(.footnote)
                .foregroundStyle(.secondary)
            DisclosureGroup("Technische Details") {
                VStack(alignment: .leading, spacing: 5) {
                    if record.activeCorrectionRevisionID != nil {
                        Label("Manuelle Therapiekorrekturen sind gespeichert.", systemImage: "pencil.circle")
                    }
                    Text("Case-ID \(record.id.uuidString)")
                    Text("Referenzzeit \((presentation?.referenceTime ?? record.captureTime).ISO8601Format())")
                }
                .font(.caption2.monospaced())
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 6)
            }
            .font(.footnote)
        }
    }

    @ToolbarContentBuilder
    private var detailToolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button("Korrigieren", systemImage: "scope") {
                presentedSheet = .correction
            }
            .disabled(!canCorrectAnalysis || record.status == .analyzing)
            Button("Simulation", systemImage: "function") {
                presentedSheet = .simulation
            }
            .disabled(presentation?.isComplete != true || record.status != .complete)
            Menu("Weitere Aktionen", systemImage: "ellipsis.circle") {
                Button("Aufnahmezeit bearbeiten", systemImage: "calendar.badge.clock") {
                    presentedSheet = .captureTime
                }
                .disabled(record.status == .analyzing)
                Button("Screenshot erneut analysieren", systemImage: "viewfinder") {
                    Task { await appModel.reanalyzeCase(caseID: record.id) }
                }
                .disabled(record.status == .analyzing)
                Button("Mit aktuellen Parametern neu berechnen", systemImage: "arrow.triangle.2.circlepath") {
                    Task { await appModel.recomputeCase(caseID: record.id) }
                }
                .disabled(!canCorrectAnalysis || record.status == .analyzing)
                Button("QA-Archiv exportieren", systemImage: "archivebox") {
                    Task { await exportCase() }
                }
                Button("Berechnungsparameter", systemImage: "slider.horizontal.3") {
                    presentedSheet = .settings
                }
            }
            .accessibilityIdentifier("case.actions")
        }
    }

    private func loadAnalysisAvailability() {
        canCorrectAnalysis = false
        guard let id = record.activeAnalysisRunID,
              let entity = try? library.analysisRuns(caseID: record.id).first(where: { $0.id == id }) else { return }
        canCorrectAnalysis = (try? JSONDecoder.insulinOCR.decode(StoredAnalysisEnvelope.self,
                                                              from: entity.encodedPayload)) != nil
            || (try? JSONDecoder.insulinOCR.decode(InsulinOCRCore.AnalysisRun.self,
                                                  from: entity.encodedPayload)) != nil
    }

    private func loadPresentation() {
        guard let runID = record.activeComputationRunID,
              let entity = try? library.computationRuns(caseID: record.id).first(where: { $0.id == runID }) else {
            presentation = nil
            return
        }
        presentation = try? JSONDecoder.insulinOCR
            .decode(StoredComputationEnvelope.self, from: entity.encodedPayload)
            .presentation
    }

    private func exportCase() async {
        do {
            let snapshot = try await CaseArchiveSnapshot.make(caseID: record.id, library: library, fileStore: appModel.fileStore)
            exportURL = try await CaseArchiveExporter().export(snapshot)
        } catch {
            exportError = error.localizedDescription
        }
    }
}

/// Open review work, with the way to resolve it, ahead of the numbers.
private struct ReviewBanner: View {
    let reason: String
    let canCorrect: Bool
    let correct: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.title3)
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) {
                Text(reason)
                    .font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                if canCorrect {
                    Button("Erkennung prüfen", action: correct)
                        .font(.subheadline.weight(.semibold))
                        .buttonStyle(.bordered)
                        .tint(.orange)
                        .accessibilityIdentifier("case.reviewBanner.correct")
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.12), in: .rect(cornerRadius: 12))
        .accessibilityElement(children: .contain)
    }
}

private enum PresentedSheet: String, Identifiable {
    case captureTime
    case correction
    case simulation
    case settings

    var id: String { rawValue }
}

private struct CaptureTimeEditor: View {
    @Environment(\.dismiss) private var dismiss
    let record: CaseEntity
    let library: CaseLibraryStore
    let appModel: AppModel
    @State private var captureTime: Date
    @State private var errorMessage: String?

    init(record: CaseEntity, library: CaseLibraryStore, appModel: AppModel) {
        self.record = record
        self.library = library
        self.appModel = appModel
        self.captureTime = record.captureTime
    }

    var body: some View {
        NavigationStack {
            Form {
                DatePicker("Aufnahmezeitpunkt", selection: $captureTime)
                Text("Beim Speichern wird das Originalbild mit diesem Zeitpunkt erneut analysiert. Bei auswertbaren Daten entsteht ein neuer Rechenlauf. Frühere Läufe bleiben erhalten.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .navigationTitle("Aufnahmezeit")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Speichern") {
                        Task {
                            do {
                                try library.updateCaptureTime(caseID: record.id, captureTime: captureTime)
                                await appModel.reanalyzeCase(caseID: record.id)
                                dismiss()
                            } catch {
                                errorMessage = error.localizedDescription
                            }
                        }
                    }
                    .disabled(record.status == .analyzing)
                }
            }
            .alert("Speichern fehlgeschlagen", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("OK") { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }
}
