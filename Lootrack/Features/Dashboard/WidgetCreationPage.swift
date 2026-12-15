import SwiftUI

struct WidgetCreationPage: View {
    @Environment(\.dismiss) private var dismiss

    let type: DashboardWidgetType
    let currency: Currency

    @State private var draft = WidgetDraft()
    @State private var editingValue: WidgetValueDraft?
    @State private var showDiscardConfirmation = false
    @State private var showSaveConfirmation = false

    @State private var operandFrames: [UUID: CGRect] = [:]
    @State private var draggedValueID: UUID?
    @State private var dragTranslation: CGFloat = 0
    @GestureState private var isReordering = false

    private let compositionSpace = "widgetComposition"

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
        .onChange(of: isReordering) { _, active in
            if !active, draggedValueID != nil {
                draggedValueID = nil
                dragTranslation = 0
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
        VStack(spacing: 10) {
            ForEach(draft.values) { value in
                if let index = draft.values.firstIndex(where: { $0.id == value.id }),
                   index > 0
                {
                    operationRow(at: index - 1)
                }

                valueRow(value)
                    .background {
                        GeometryReader { geometry in
                            Color.clear.preference(
                                key: WidgetOperandFramesKey.self,
                                value: [value.id: geometry.frame(in: .named(compositionSpace))]
                            )
                        }
                    }
                    .opacity(draggedValueID == value.id ? 0.25 : 1)
                    .overlay {
                        if draggedValueID != nil,
                           draggedValueID != value.id,
                           dropTarget(translation: dragTranslation) == value.id
                        {
                            RoundedRectangle(cornerRadius: 24)
                                .strokeBorder(Color.accentColor, lineWidth: 2)
                                .allowsHitTesting(false)
                        }
                    }
            }
        }
        .coordinateSpace(name: compositionSpace)
        .onPreferenceChange(WidgetOperandFramesKey.self) { frames in
            operandFrames = frames
        }
        .overlay(alignment: .topLeading) {
            // Only the active operand is drawn above the stationary expression.
            if let draggedValueID,
               let value = draft.values.first(where: { $0.id == draggedValueID }),
               let frame = operandFrames[draggedValueID]
            {
                valueCard(value)
                    .frame(width: frame.width, height: frame.height)
                    .shadow(color: .black.opacity(0.25), radius: 8, y: 4)
                    .position(x: frame.midX, y: frame.midY + dragTranslation)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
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

    private func valueCard(_ value: WidgetValueDraft) -> some View {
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
                .contentShape(Rectangle())
                .highPriorityGesture(reorderGesture(for: value.id))
                .accessibilityLabel("Reorder value")
        }
        .padding(.leading, 20)
        .padding(.trailing, 12)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemGroupedBackground),
                    in: .rect(cornerRadius: 24))
        .contentShape(.rect(cornerRadius: 24))
    }

    private func valueRow(_ value: WidgetValueDraft) -> some View {
        valueCard(value)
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

    private func reorderGesture(for id: UUID) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(compositionSpace))
            .updating($isReordering) { _, active, _ in
                active = true
            }
            .onChanged { gesture in
                guard draft.values.count > 1, operandFrames[id] != nil,
                      draggedValueID == nil || draggedValueID == id
                else { return }

                draggedValueID = id
                dragTranslation = gesture.translation.height
            }
            .onEnded { gesture in
                guard draggedValueID == id else { return }

                let target = dropTarget(translation: gesture.translation.height)

                withAnimation {
                    draggedValueID = nil
                    dragTranslation = 0

                    if let target,
                       let index = draft.values.firstIndex(where: { $0.id == target })
                    {
                        moveValue(id, to: index)
                    }
                }
            }
    }

    private func dropTarget(translation: CGFloat) -> UUID? {
        guard let draggedValueID,
              let sourceFrame = operandFrames[draggedValueID]
        else { return nil }

        let center = sourceFrame.midY + translation

        return draft.values.compactMap { value -> (UUID, CGFloat)? in
            guard let frame = operandFrames[value.id] else { return nil }
            return (value.id, abs(frame.midY - center))
        }
        .min { $0.1 < $1.1 }?.0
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

private nonisolated struct WidgetOperandFramesKey: PreferenceKey {
    static let defaultValue: [UUID: CGRect] = [:]

    static func reduce(value: inout [UUID: CGRect],
                       nextValue: () -> [UUID: CGRect])
    {
        value.merge(nextValue(), uniquingKeysWith: { _, latest in latest })
    }
}
