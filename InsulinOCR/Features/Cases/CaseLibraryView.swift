import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct CaseLibraryView: View {
    @Bindable var appModel: AppModel
    @Bindable var library: CaseLibraryStore
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var showSettings = false
    @State private var showFileImporter = false
    @State private var deletionID: UUID?
    @State private var deletionError: String?
    @State private var searchText = ""
    @State private var filter: CaseListFilter = .all
    @AppStorage("caseList.grouping") private var groupingRaw = CaseListGrouping.day.rawValue
    @AppStorage("caseList.order") private var orderRaw = CaseListOrder.newestFirst.rawValue

    private var grouping: CaseListGrouping { CaseListGrouping(rawValue: groupingRaw) ?? .day }
    private var order: CaseListOrder { CaseListOrder(rawValue: orderRaw) ?? .newestFirst }

    var body: some View {
        NavigationSplitView {
            caseList
                .navigationTitle("Cases")
                .toolbar { libraryToolbar }
        } detail: {
            if let selectedCaseID = library.selectedCaseID,
               let record = library.caseRecord(id: selectedCaseID) {
                CaseDetailView(appModel: appModel, library: library, record: record)
            } else {
                EmptyCaseSelectionView()
            }
        }
        .navigationSplitViewStyle(.balanced)
        .sheet(isPresented: $showSettings) {
            SettingsView(appModel: appModel, settings: appModel.settings)
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.image],
            allowsMultipleSelection: false,
            onCompletion: handleFileImport
        )
        .onChange(of: selectedPhoto) { _, item in
            guard let item else { return }
            Task { await importPhoto(item) }
        }
        .alert(
            "Hinweis",
            isPresented: Binding(
                get: { appModel.importNotice != nil },
                set: { if !$0 { appModel.dismissNotice() } }
            )
        ) {
            Button("OK") { appModel.dismissNotice() }
        } message: {
            Text(appModel.importNotice ?? "")
        }
        .confirmationDialog("Case löschen?", isPresented: Binding(
            get: { deletionID != nil },
            set: { if !$0 { deletionID = nil } }
        ), titleVisibility: .visible) {
            Button("Case und Screenshot löschen", role: .destructive) {
                guard let id = deletionID else { return }
                deletionID = nil
                Task {
                    do {
                        try await library.deleteCase(caseID: id)
                        if library.selectedCaseID == id { library.selectedCaseID = nil }
                    } catch { deletionError = error.localizedDescription }
                }
            }
            Button("Abbrechen", role: .cancel) { deletionID = nil }
        } message: {
            Text("Die lokalen Bilddaten werden entfernt. Bei aktivierter iCloud-Synchronisierung wird die Löschung auch auf andere Geräte übertragen.")
        }
        .alert("Löschen fehlgeschlagen", isPresented: Binding(
            get: { deletionError != nil },
            set: { if !$0 { deletionError = nil } }
        )) {
            Button("OK") { deletionError = nil }
        } message: {
            Text(deletionError ?? "")
        }
    }

    private var caseList: some View {
        let visible = library.cases.filter { filter.includes($0.status) && $0.matchesSearch(searchText) }
        let sections = CaseListSectioner.sections(
            for: visible,
            grouping: grouping,
            order: order
        )
        let reviewCases = library.cases.filter { $0.status == .needsReview }
        return List(selection: $library.selectedCaseID) {
            if library.cases.isEmpty {
                ContentUnavailableView {
                    Label("Noch keine Cases", systemImage: "photo.on.rectangle.angled")
                } description: {
                    Text("Teile einen Querformat-Screenshot aus CamAPS FX oder importiere ihn hier.")
                }
                .listRowBackground(Color.clear)
            } else {
                Section {
                    filterChips(reviewCount: reviewCases.count)
                        .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                        .listRowBackground(Color.clear)
                    if filter == .all, searchText.isEmpty, let oldest = reviewCases.last {
                        ReviewCallout(count: reviewCases.count, oldest: oldest) {
                            withAnimation { filter = .review }
                        }
                    }
                }
                if sections.isEmpty {
                    emptyResult
                        .listRowBackground(Color.clear)
                }
                ForEach(sections) { section in
                    Section {
                        ForEach(section.cases) { record in
                            NavigationLink(value: record.id) {
                                CaseRow(
                                    record: record,
                                    grouping: grouping,
                                    glucoseUnit: appModel.settings.glucoseUnit
                                )
                            }
                            .accessibilityIdentifier("case.row.\(record.id.uuidString)")
                            .swipeActions {
                                Button("Löschen", systemImage: "trash", role: .destructive) {
                                    deletionID = record.id
                                }
                            }
                            .contextMenu { rowMenu(for: record) }
                        }
                    } header: {
                        HStack {
                            Text(section.title)
                            Spacer()
                            Text("\(section.cases.count)")
                                .monospacedDigit()
                                .accessibilityLabel(Text("\(section.cases.count) Cases"))
                        }
                    }
                    .modifier(SectionIndexLabel(label: section.indexLabel))
                }
            }
        }
        .modifier(SectionIndexVisible())
        .searchable(text: $searchText, prompt: Text("Datum, Status oder Grund"))
        .modifier(LibrarySubtitle(total: library.cases.count, review: reviewCases.count))
        .overlay {
            if appModel.isProcessingImports {
                ProgressView("Import wird verarbeitet …")
                    .padding()
                    .background(.regularMaterial, in: .rect(cornerRadius: 12))
            }
        }
    }

    private func filterChips(reviewCount: Int) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(CaseListFilter.allCases) { option in
                    let selected = filter == option
                    Button {
                        withAnimation { filter = option }
                    } label: {
                        HStack(spacing: 4) {
                            Text(option.title)
                            if option == .review, reviewCount > 0 {
                                Text("\(reviewCount)").monospacedDigit()
                            }
                        }
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 12)
                        .frame(minHeight: 32)
                        .foregroundStyle(selected ? Color.white : Color.primary)
                        .background(
                            selected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.fill.tertiary),
                            in: Capsule()
                        )
                        .contentShape(Capsule())
                    }
                    // Without this, a tap anywhere in the list row triggers the first chip.
                    .buttonStyle(.borderless)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(.horizontal, 16)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Filter"))
    }

    @ViewBuilder
    private var emptyResult: some View {
        if !searchText.isEmpty {
            ContentUnavailableView.search(text: searchText)
        } else {
            ContentUnavailableView {
                Label("Keine Cases", systemImage: "line.3.horizontal.decrease.circle")
            } description: {
                Text("Kein Case hat den Status „\(String(localized: filter.title))“.")
            } actions: {
                Button("Alle anzeigen") { withAnimation { filter = .all } }
            }
        }
    }

    @ViewBuilder
    private func rowMenu(for record: CaseEntity) -> some View {
        Button("Screenshot erneut analysieren", systemImage: "viewfinder") {
            Task { await appModel.reanalyzeCase(caseID: record.id) }
        }
        .disabled(record.status == .analyzing)
        Divider()
        Button("Löschen", systemImage: "trash", role: .destructive) {
            deletionID = record.id
        }
    }

    @ToolbarContentBuilder
    private var libraryToolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button("Einstellungen", systemImage: "gearshape") {
                showSettings = true
            }
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            Menu("Darstellung", systemImage: "line.3.horizontal.decrease.circle") {
                Picker("Gruppieren nach", selection: $groupingRaw) {
                    ForEach(CaseListGrouping.allCases) { option in
                        Text(option.title).tag(option.rawValue)
                    }
                }
                .pickerStyle(.inline)
                Picker("Reihenfolge", selection: $orderRaw) {
                    ForEach(CaseListOrder.allCases) { option in
                        Text(option.title).tag(option.rawValue)
                    }
                }
                .pickerStyle(.inline)
                Picker("Status", selection: $filter) {
                    ForEach(CaseListFilter.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
                .pickerStyle(.menu)
            }
            Menu("Importieren", systemImage: "plus") {
                PhotosPicker(selection: $selectedPhoto, matching: .images) {
                    Label("Aus Fotos", systemImage: "photo")
                }
                Button("Aus Dateien", systemImage: "folder") {
                    showFileImporter = true
                }
            }
        }
    }

    private func importPhoto(_ item: PhotosPickerItem) async {
        defer { selectedPhoto = nil }
        guard let data = try? await item.loadTransferable(type: Data.self) else {
            return
        }
        await appModel.importImageData(
            data,
            suggestedName: "CamAPS-Screenshot-\(Date.now.ISO8601Format()).png",
            typeIdentifier: item.supportedContentTypes.first?.identifier ?? UTType.png.identifier
        )
    }

    private func handleFileImport(_ result: Result<[URL], any Error>) {
        guard case .success(let urls) = result, let url = urls.first else { return }
        Task {
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url, options: [.mappedIfSafe]) else { return }
            let resources = try? url.resourceValues(forKeys: [.contentTypeKey, .creationDateKey])
            let type = resources?.contentType?.identifier ?? UTType.png.identifier
            await appModel.importImageData(
                data,
                suggestedName: url.lastPathComponent,
                typeIdentifier: type,
                fileCaptureTime: resources?.creationDate
            )
        }
    }
}

private struct CaseRow: View {
    let record: CaseEntity
    let grouping: CaseListGrouping
    let glucoseUnit: GlucoseDisplayUnit

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: record.status.systemImage)
                .font(.title3)
                .foregroundStyle(record.status.color)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(timeText)
                    .font(.headline.monospacedDigit())
                    .lineLimit(1)
                Text(detailText)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(record.status == .needsReview ? Color.orange : Color.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityValue(Text(record.status.title))
    }

    /// The section header already names the day, week or month.
    private var timeText: String {
        let time = record.captureTime
        switch grouping {
        case .day:
            return time.formatted(date: .omitted, time: .shortened)
        case .week:
            return time.formatted(.dateTime.weekday(.abbreviated).hour().minute())
        case .month:
            return time.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute())
        }
    }

    private var detailText: String {
        switch record.status {
        case .complete:
            guard record.hasCurrentListSummary else { return String(localized: record.status.title) }
            var parts: [String] = []
            if let iob = record.summaryTotalIOB {
                parts.append(String(localized: "IOB \(iob.formatted(.number.precision(.fractionLength(2)))) IE"))
            }
            if let carbs = record.summaryActiveCarbohydrates {
                parts.append(String(localized: "KH \(carbs.formatted(.number.precision(.fractionLength(0)))) g"))
            }
            if let glucose = record.summaryLatestGlucoseMmolL {
                parts.append(glucoseText(glucose))
            }
            return parts.isEmpty ? String(localized: record.status.title) : parts.joined(separator: " · ")
        case .needsReview:
            return record.reviewReason ?? String(localized: record.status.title)
        default:
            return String(localized: record.status.title)
        }
    }

    private func glucoseText(_ mmolL: Double) -> String {
        switch glucoseUnit {
        case .mmolL:
            "\((mmolL).formatted(.number.precision(.fractionLength(1)))) \(glucoseUnit.label)"
        case .mgdL:
            "\((mmolL * 18).formatted(.number.precision(.fractionLength(0)))) \(glucoseUnit.label)"
        }
    }
}

/// Points at open review work without scrolling. Tapping filters the list.
private struct ReviewCallout: View {
    let count: Int
    let oldest: CaseEntity
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: "person.crop.circle.badge.questionmark")
                    .font(.title2)
                    .foregroundStyle(.orange)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(count == 1 ? "1 Case zu prüfen" : "\(count) Cases zu prüfen")
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Text("Ältester offen: \(oldest.captureTime.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Text("Anzeigen")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("caseList.reviewCallout")
    }
}

/// iOS 26 shows a month index on the trailing edge for long lists.
private struct SectionIndexLabel: ViewModifier {
    let label: String?

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *), let label {
            content.sectionIndexLabel(Text(label))
        } else {
            content
        }
    }
}

private struct SectionIndexVisible: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.listSectionIndexVisibility(.visible)
        } else {
            content
        }
    }
}

/// Count and open review work under the large title (iOS 26 and later).
private struct LibrarySubtitle: ViewModifier {
    let total: Int
    let review: Int

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *), total > 0 {
            content.navigationSubtitle(subtitle)
        } else {
            content
        }
    }

    private var subtitle: String {
        let cases = total == 1 ? String(localized: "1 Case") : String(localized: "\(total) Cases")
        guard review > 0 else { return cases }
        return cases + " · " + String(localized: "\(review) zu prüfen")
    }
}

private struct EmptyCaseSelectionView: View {
    var body: some View {
        ContentUnavailableView {
            Label("Case auswählen", systemImage: "waveform.path.ecg.rectangle")
        } description: {
            Text("Wähle links einen analysierten Case aus oder importiere einen Screenshot.")
        }
    }
}
