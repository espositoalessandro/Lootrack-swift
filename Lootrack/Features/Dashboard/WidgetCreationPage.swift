import SwiftData
import SwiftUI

struct WidgetCreationPage: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.modelContext) private var modelContext

    @Query(TransactionQueries.active) private var transactions: [Transaction]
    @Query(CategoryQueries.activeByName) private var categories: [Category]
    @Query(SubcategoryQueries.activeByName) private var subcategories: [Subcategory]
    @Query(sort: \DashboardWidgetPlacement.position) private var placements: [DashboardWidgetPlacement]
    @Query private var records: [DashboardWidgetRecord]

    let type: DashboardWidgetType
    let currency: Currency

    private let existingWidget: DashboardWidgetDefinition?
    @State private var initialDraft: WidgetDraft
    @State private var draft: WidgetDraft
    @State private var editingValue: WidgetValueDraft?
    @State private var showDiscardConfirmation = false
    @State private var showSaveError = false

    @State private var operandFrames: [UUID: CGRect] = [:]
    @State private var reorder: WidgetValueReorder?
    @State private var dragTranslation: CGFloat = 0
    @GestureState private var isReordering = false

    private let compositionSpace = "widgetComposition"

    init(type: DashboardWidgetType, currency: Currency) {
        let draft = WidgetDraft()
        self.type = type
        self.currency = currency
        existingWidget = nil
        _initialDraft = State(initialValue: draft)
        _draft = State(initialValue: draft)
    }

    init(widget: DashboardWidgetDefinition, currency: Currency) {
        let draft = WidgetDraft(widget: widget)
        type = widget.type
        self.currency = currency
        existingWidget = widget
        _initialDraft = State(initialValue: draft)
        _draft = State(initialValue: draft)
    }

    private var navigationTitle: LocalizedStringKey {
        switch (existingWidget != nil, type) {
        case (false, .numeric): "New Numeric Widget"
        case (false, .chart): "New Chart Widget"
        case (true, .numeric): "Edit Numeric Widget"
        case (true, .chart): "Edit Chart Widget"
        }
    }

    private var reorderAnimation: Animation? {
        reduceMotion ? nil : .spring(duration: 0.24, bounce: 0)
    }

    private var canSave: Bool {
        !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && draft.definition(type: type, currency: currency) != nil && reorder == nil
    }

    var body: some View {
        Form {
            Section {
                preview
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)

                if type == .chart {
                    Slider(value: $draft.chartZoom,
                           in: 0 ... 1,
                           step: 0.05)
                    {
                        Text("Chart Width")
                    } minimumValueLabel: {
                        Text("Fit")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } maximumValueLabel: {
                        Text("Wide")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }
            } header: {
                Text("Preview")
            } footer: {
                Text("Preview in \(currency.code)")
            }

            Section("General") {
                TextField("Title", text: $draft.title)

                TextField("Description (Optional)", text: $draft.description, axis: .vertical)
                    .lineLimit(2 ... 5)

                if type == .chart {
                    Picker("Chart Style",
                           selection: $draft.chartStyle)
                    {
                        Text("Candlesticks")
                            .tag(WidgetChartStyle.candlesticks)

                        Text("Line")
                            .tag(WidgetChartStyle.line)
                    }
                    .pickerStyle(.segmented)

                    Picker("Group By", selection: $draft.grouping) {
                        ForEach(WidgetGrouping.allCases, id: \.self) { grouping in
                            Text(grouping.rawValue.capitalized)
                                .tag(grouping)
                        }
                    }

                    Toggle("Show Overall Value", isOn: $draft.showOverallValue)
                    if draft.showOverallValue {
                        Toggle("Show Sign and Color", isOn: $draft.showSignedOverallValue)
                    }
                    Toggle("Color Graph by Sign", isOn: $draft.colorGraphBySign)
                } else {
                    Toggle("Show Sign and Color", isOn: $draft.showSignedOverallValue)
                }
            }

            if !draft.values.isEmpty {
                Section {
                    composition
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                } header: {
                    Text("Values")
                } footer: {
                    if draft.values.count > 1 {
                        Text("Drag the handles to rearrange values.")
                    }
                }
            }

            Section {
                Button {
                    editingValue = WidgetValueDraft()
                } label: {
                    Label("Add Value", systemImage: "plus.circle.fill")
                }
            }
        }
        .onChange(of: isReordering) { _, active in
            if !active, let reorder, !reorder.isSettling {
                finishReorder(at: reorder.source)
            }
        }
        .navigationTitle(navigationTitle)
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") {
                    if draft == initialDraft {
                        dismiss()
                    } else {
                        showDiscardConfirmation = true
                    }
                }
            }

            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    save()
                }
                .disabled(!canSave)
            }
        }
        .sheet(item: $editingValue) { value in
            WidgetValueForm(value: value, currency: currency) { updatedValue in
                draft.save(updatedValue)
            }
        }
        .alert("Discard changes?", isPresented: $showDiscardConfirmation) {
            Button("Keep Editing", role: .cancel) {}

            Button("Discard Changes", role: .destructive) {
                dismiss()
            }
        } message: {
            Text("Your unsaved changes will be lost.")
        }
        .alert("Widget Could Not Be Saved", isPresented: $showSaveError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Try again.")
        }
    }

    private func save() {
        guard canSave,
              let definition = draft.definition(type: type, currency: currency)
        else { return }

        do {
            if let existingWidget {
                guard let record = records.first(where: { $0.id == existingWidget.id.uuidString })
                else {
                    showSaveError = true
                    return
                }

                try modelContext.transaction {
                    try record.update(definition)
                }
            } else {
                let record = try DashboardWidgetRecord(definition)
                let position = (placements.last?.position ?? -1) + 1

                try modelContext.transaction {
                    modelContext.insert(record)
                    modelContext.insert(DashboardWidgetPlacement(widgetID: record.id, position: position))
                }
            }

            dismiss()
        } catch {
            modelContext.rollback()
            showSaveError = true
        }
    }

    private var preview: some View {
        let title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        var definition = draft.definition(type: type, currency: currency) ?? DashboardWidgetDefinition(
            title: title,
            description: draft.trimmedDescription,
            type: type,
            primaryValue: WidgetValue(),
            grouping: type == .chart ? draft.grouping : nil,
            chartStyle: type == .chart ? draft.chartStyle : nil,
            chartZoom: type == .chart ? draft.chartZoom : nil,
            showOverallValue: draft.showOverallValue,
            showSignedOverallValue: draft.showSignedOverallValue,
            colorGraphBySign: draft.colorGraphBySign
        )
        definition.title = title.isEmpty ? String(localized: "Untitled Widget") : title

        let result: DashboardWidgetResult
        if draft.values.isEmpty {
            result = type == .numeric ? .numeric(0) : .chart([], overallValue: draft.showOverallValue ? 0 : nil)
        } else {
            result = DashboardWidgetEvaluator(currency: currency)
                .evaluate(definition, transactions: transactions)
        }

        return DashboardGridLayout(spans: [definition.width.rawValue]) {
            DashboardWidgetCard(widget: definition,
                                result: result,
                                currency: currency)
        }
    }

    private var composition: some View {
        VStack(spacing: 10) {
            ForEach(compositionRows) { row in
                switch row {
                case .operation(let index):
                    operationRow(at: index)

                case .value(let value):
                    operandRow(value)
                }
            }
        }
        .coordinateSpace(name: compositionSpace)
        .onPreferenceChange(WidgetOperandFramesKey.self) { frames in
            operandFrames = frames
        }
        .overlay(alignment: .topLeading) {
            if let reorder,
               let value = draft.values.first(where: { $0.id == reorder.id })
            {
                let frame = reorder.sourceFrame
                valueCard(value)
                    .frame(width: frame.width, height: frame.height)
                    .shadow(color: .black.opacity(0.25), radius: 8, y: 4)
                    .position(x: frame.midX, y: frame.midY + dragTranslation)
                    .transaction { transaction in
                        if !reorder.isSettling { transaction.animation = nil }
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }

    private var compositionRows: [WidgetCompositionRow] {
        var values = draft.values
        if let reorder, reorder.source != reorder.target {
            let value = values.remove(at: reorder.source)
            values.insert(value, at: reorder.target)
        }

        var rows: [WidgetCompositionRow] = []
        for (index, value) in values.enumerated() {
            if index > 0 { rows.append(.operation(index - 1)) }
            rows.append(.value(value))
        }
        return rows
    }

    private func operandRow(_ value: WidgetValueDraft) -> some View {
        let isDragged = reorder?.id == value.id

        return valueCard(value, isPlaceholder: isDragged)
            .accessibilityHidden(isDragged)
            .background {
                GeometryReader { geometry in
                    Color.clear.preference(
                        key: WidgetOperandFramesKey.self,
                        value: [value.id: geometry.frame(in: .named(compositionSpace))]
                    )
                }
            }
    }

    private func operationRow(at index: Int) -> some View {
        Picker("Operation", selection: $draft.operations[index]) {
            Text("+").tag(WidgetOperation.add)
            Text("−").tag(WidgetOperation.subtract)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .accessibilityLabel("Operation")
        .frame(width: 100)
        .frame(maxWidth: .infinity)
    }

    private func valueCard(_ value: WidgetValueDraft, isPlaceholder: Bool = false) -> some View {
        HStack(spacing: 12) {
            Button {
                editingValue = value
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(value.title(categories: categories))
                        .foregroundStyle(.primary)

                    Text(value.summary(categories: categories, subcategories: subcategories))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Edit value")
            .opacity(isPlaceholder ? 0 : 1)
            .allowsHitTesting(reorder == nil)

            HStack(spacing: 0) {
                valueMenu(value)
                    .opacity(isPlaceholder ? 0 : 1)
                    .allowsHitTesting(reorder == nil)

                if draft.values.count > 1 {
                    Color.clear
                        .overlay {
                            Image(systemName: "line.3.horizontal")
                                .foregroundStyle(.secondary)
                                .opacity(isPlaceholder ? 0 : 1)
                        }
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                        .highPriorityGesture(reorderGesture(for: value.id))
                        .accessibilityHidden(true)
                }
            }
        }
        .padding(.leading, 20)
        .padding(.trailing, 12)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            let shape = RoundedRectangle(cornerRadius: 24)
            if isPlaceholder {
                shape.strokeBorder(.quaternary, style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
            } else {
                shape.fill(Color(uiColor: .secondarySystemGroupedBackground))
            }
        }
        .contentShape(.rect(cornerRadius: 24))
    }

    private func valueMenu(_ value: WidgetValueDraft) -> some View {
        Menu {
            let index = draft.values.firstIndex(where: { $0.id == value.id })

            if let index, index > 0 {
                Button {
                    withAnimation(reorderAnimation) {
                        moveValue(value.id, to: index - 1)
                    }
                } label: {
                    Label("Move Up", systemImage: "arrow.up")
                }
            }

            if let index, index + 1 < draft.values.count {
                Button {
                    withAnimation(reorderAnimation) {
                        moveValue(value.id, to: index + 1)
                    }
                } label: {
                    Label("Move Down", systemImage: "arrow.down")
                }
            }

            Button(role: .destructive) {
                removeValue(value.id)
            } label: {
                Label("Delete", systemImage: "trash")
            }
        } label: {
            Image(systemName: "ellipsis")
                .foregroundStyle(.secondary)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Options for \(value.title(categories: categories))")
    }

    private func reorderGesture(for id: UUID) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named(compositionSpace))
            .updating($isReordering) { _, active, _ in
                active = true
            }
            .onChanged { gesture in
                if reorder == nil { beginReorder(for: id) }
                guard let reorder, reorder.id == id, !reorder.isSettling
                else { return }

                dragTranslation = gesture.translation.height
                let target = reorder.destination(for: dragTranslation)
                if reorder.target != target {
                    withAnimation(reorderAnimation) {
                        self.reorder?.target = target
                    }
                }
            }
            .onEnded { gesture in
                guard let reorder, reorder.id == id, !reorder.isSettling
                else { return }

                finishReorder(at: reorder.destination(for: gesture.translation.height))
            }
    }

    private func beginReorder(for id: UUID) {
        let frames = draft.values.compactMap { operandFrames[$0.id] }
        guard frames.count == draft.values.count,
              let source = draft.values.firstIndex(where: { $0.id == id })
        else { return }

        reorder = WidgetValueReorder(id: id, source: source, frames: frames, target: source)
    }

    private func finishReorder(at target: Int) {
        guard let reorder, !reorder.isSettling else { return }

        withAnimation(reorderAnimation, completionCriteria: .removed) {
            self.reorder?.target = target
            self.reorder?.isSettling = true
            dragTranslation = reorder.translation(to: target)
        } completion: {
            moveValue(reorder.id, to: target)
            self.reorder = nil
            dragTranslation = 0
        }
    }

    private func moveValue(_ id: UUID, to target: Int) {
        guard let source = draft.values.firstIndex(where: { $0.id == id }),
              draft.values.indices.contains(target),
              source != target
        else { return }

        let value = draft.values.remove(at: source)
        draft.values.insert(value, at: target)
    }

    private func removeValue(_ id: UUID) {
        guard let index = draft.values.firstIndex(where: { $0.id == id })
        else { return }

        withAnimation {
            draft.remove(at: IndexSet(integer: index))
        }
    }
}

private enum WidgetCompositionRow: Identifiable {
    enum ID: Hashable {
        case operation(Int)
        case value(UUID)
    }

    case operation(Int)
    case value(WidgetValueDraft)

    var id: ID {
        switch self {
        case .operation(let index): .operation(index)
        case .value(let value): .value(value.id)
        }
    }
}

private struct WidgetValueReorder {
    let id: UUID
    let source: Int
    let frames: [CGRect]
    var target: Int
    var isSettling = false

    var sourceFrame: CGRect { frames[source] }

    func destination(for translation: CGFloat) -> Int {
        let center = sourceFrame.midY + translation
        let threshold: CGFloat = 6
        var destination = target

        // The gaps at pickup stay stable while the cards animate around the drag.
        while destination > 0, center < gap(before: destination) - threshold {
            destination -= 1
        }
        while destination + 1 < frames.count, center > gap(before: destination + 1) + threshold {
            destination += 1
        }
        return destination
    }

    func translation(to destination: Int) -> CGFloat {
        // The reordered range keeps its original outer edges, even with uneven card heights.
        if destination < source { return frames[destination].minY - sourceFrame.minY }
        if destination > source { return frames[destination].maxY - sourceFrame.maxY }
        return 0
    }

    private func gap(before index: Int) -> CGFloat {
        (frames[index - 1].maxY + frames[index].minY) / 2
    }
}

private nonisolated struct WidgetOperandFramesKey: PreferenceKey {
    static let defaultValue: [UUID: CGRect] = [:]

    static func reduce(value: inout [UUID: CGRect],
                       nextValue: () -> [UUID: CGRect])
    {
        value.merge(nextValue(), uniquingKeysWith: { _, latest in latest })
    }
}
