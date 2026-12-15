import SwiftUI

struct WidgetCreationPage: View {
    @Environment(\.dismiss) private var dismiss

    let type: DashboardWidgetType
    let currency: Currency

    @State private var draft = WidgetDraft()
    @State private var editingValue: WidgetValueDraft?
    @State private var showDiscardConfirmation = false
    @State private var showSaveConfirmation = false

    private var canSave: Bool {
        !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !draft.values.isEmpty
    }

    var body: some View {
        Form {
            Section {
                preview
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            } header: {
                Text("Preview")
            } footer: {
                Text("Illustrative data only. This preview does not use your transactions.")
            }

            Section("General") {
                TextField("Title", text: $draft.title)

                if type == .chart {
                    Picker("Group By", selection: $draft.grouping) {
                        ForEach(WidgetGrouping.allCases, id: \.self) { grouping in
                            Text(grouping.rawValue.capitalized)
                                .tag(grouping)
                        }
                    }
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
                    Text("Drag values to rearrange them. Operators stay in place.")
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
        .navigationTitle(type == .numeric ? Text("New Numeric Widget") : Text("New Chart Widget"))
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") {
                    if draft == WidgetDraft() {
                        dismiss()
                    } else {
                        showDiscardConfirmation = true
                    }
                }
            }

            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    showSaveConfirmation = true
                }
                .disabled(!canSave)
            }
        }
        .sheet(item: $editingValue) { value in
            WidgetValueForm(value: value, currency: currency) { updatedValue in
                draft.save(updatedValue)
            }
        }
        .confirmationDialog("Discard this widget?",
                            isPresented: $showDiscardConfirmation,
                            titleVisibility: .visible)
        {
            Button("Discard Changes", role: .destructive) {
                dismiss()
            }

            Button("Keep Editing", role: .cancel) {}
        }
        .alert("Prototype Complete", isPresented: $showSaveConfirmation) {
            Button("Return to Dashboard") {
                dismiss()
            }

            Button("Keep Editing", role: .cancel) {}
        } message: {
            Text("The widget is not saved in this prototype.")
        }
    }

    private var preview: some View {
        let title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let definition = DashboardWidgetDefinition(
            title: title.isEmpty ? String(localized: "Untitled Widget") : title,
            type: type,
            primaryValue: WidgetValue(),
            grouping: type == .chart ? draft.grouping : nil
        )

        return DashboardGridLayout(spans: [definition.width.rawValue]) {
            DashboardWidgetCard(widget: definition,
                                result: draft.sampleResult(type: type, currency: currency),
                                currency: currency)
        }
    }

    private var composition: some View {
        WidgetCompositionLayout(valueCount: draft.values.count) {
            ForEach(draft.values) { value in
                valueRow(value)
            }
            .reorderable()

            ForEach(draft.operations.indices, id: \.self) { index in
                operationRow(at: index)
            }
        }
        .reorderContainer(for: WidgetValueDraft.self) { difference in
            apply(difference)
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

    private func valueRow(_ value: WidgetValueDraft) -> some View {
        HStack(spacing: 12) {
            Button {
                editingValue = value
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(value.title)
                            .foregroundStyle(.primary)

                        Text(value.summary)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Image(systemName: "line.3.horizontal")
                .foregroundStyle(.secondary)
                .frame(minWidth: 44, minHeight: 44)
                .accessibilityHidden(true)
        }
        .padding(.leading, 20)
        .padding(.trailing, 12)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemGroupedBackground),
                    in: .rect(cornerRadius: 24))
        .contentShape(.rect(cornerRadius: 24))
        .contextMenu {
            let index = draft.values.firstIndex(where: { $0.id == value.id })

            if let index, index > 0 {
                Button {
                    moveValue(value.id, to: index - 1)
                } label: {
                    Label("Move Up", systemImage: "arrow.up")
                }
            }

            if let index, index + 1 < draft.values.count {
                Button {
                    moveValue(value.id, to: index + 1)
                } label: {
                    Label("Move Down", systemImage: "arrow.down")
                }
            }

            Button(role: .destructive) {
                removeValue(value.id)
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }

    private func apply(_ difference: ReorderDifference<WidgetValueDraft.ID, ReorderableSingleCollectionIdentifier>) {
        let sourceIDs = Set(difference.sources)
        let moved = difference.sources.compactMap { id in
            draft.values.first { $0.id == id }
        }
        guard !moved.isEmpty else { return }

        var reordered = draft.values.filter { !sourceIDs.contains($0.id) }

        switch difference.destination.position {
        case .before(let destinationID):
            let index = reordered.firstIndex { $0.id == destinationID } ?? reordered.endIndex
            reordered.insert(contentsOf: moved, at: index)
        case .end:
            reordered.append(contentsOf: moved)
        }

        // Operators are positional and must not move with their operands.
        draft.values = reordered
    }

    private func moveValue(_ id: UUID, to target: Int) {
        guard let source = draft.values.firstIndex(where: { $0.id == id }),
              draft.values.indices.contains(target),
              source != target
        else { return }

        withAnimation {
            let value = draft.values.remove(at: source)
            draft.values.insert(value, at: target)
        }
    }

    private func removeValue(_ id: UUID) {
        guard let index = draft.values.firstIndex(where: { $0.id == id })
        else { return }

        withAnimation {
            draft.remove(at: IndexSet(integer: index))
        }
    }
}

// Operands form one native reorderable collection. Operators are separate
// layout children, placed in the gaps rather than attached to the values.
private nonisolated struct WidgetCompositionLayout: Layout {
    let valueCount: Int

    private let spacing: CGFloat = 10

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? subviews.map {
            $0.sizeThatFits(.unspecified).width
        }.max() ?? 0

        let frames = frames(for: subviews, width: width)

        return CGSize(width: width,
                      height: frames.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let frames = frames(for: subviews, width: bounds.width)

        for (index, frame) in frames.enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + frame.minX,
                                              y: bounds.minY + frame.minY),
                                  anchor: .topLeading,
                                  proposal: ProposedViewSize(width: frame.width,
                                                             height: frame.height))
        }
    }

    private func frames(for subviews: Subviews, width: CGFloat) -> [CGRect] {
        let operandCount = min(valueCount, subviews.count)
        guard operandCount > 0 else { return [] }

        var frames = Array(repeating: CGRect.zero, count: subviews.count)
        var y: CGFloat = 0

        func place(_ index: Int) {
            let size = subviews[index].sizeThatFits(ProposedViewSize(width: width, height: nil))
            frames[index] = CGRect(x: 0, y: y, width: width, height: size.height)
            y += size.height + spacing
        }

        for index in 0 ..< operandCount {
            if index > 0 {
                let operatorIndex = operandCount + index - 1

                if operatorIndex < subviews.count {
                    place(operatorIndex)
                }
            }

            place(index)
        }

        return frames
    }
}
