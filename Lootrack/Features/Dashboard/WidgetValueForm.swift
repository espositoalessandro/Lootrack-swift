import SwiftData
import SwiftUI

struct WidgetValueForm: View {
    private enum AmountField: Hashable {
        case minimum, maximum
    }

    @Environment(\.dismiss) private var dismiss

    let currency: Currency
    let onSave: (WidgetValueDraft) -> Void

    @Query(CategoryQueries.activeByName) private var categories: [Category]
    @Query(SubcategoryQueries.activeByName) private var subcategories: [Subcategory]
    @Query(TagQueries.byName) private var tags: [Tag]

    @State private var draft: WidgetValueDraft
    @FocusState private var focusedAmount: AmountField?

    private var matchingCategories: [Category] {
        categories.filter { draft.transactionType == nil || $0.type == draft.transactionType }
    }

    private var matchingSubcategories: [Subcategory] {
        let categoryIds = Set(matchingCategories.map(\.id))
        let allowedIds = draft.categoryIds.isEmpty ? categoryIds : categoryIds.intersection(draft.categoryIds)
        return subcategories.filter { allowedIds.contains($0.categoryId) }
    }

    private var subcategoryOptions: [WidgetFilterOption<UUID>] {
        let parentNames = Dictionary(uniqueKeysWithValues: matchingCategories.map { ($0.id, $0.name) })
        return matchingSubcategories.map { subcategory in
            let title = parentNames[subcategory.categoryId].map { "\(subcategory.name) · \($0)" } ?? subcategory.name
            return WidgetFilterOption(id: subcategory.id, title: title)
        }
    }

    init(value: WidgetValueDraft,
         currency: Currency,
         onSave: @escaping (WidgetValueDraft) -> Void)
    {
        _draft = State(initialValue: value)
        self.currency = currency
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("General") {
                    TextField("Label (Optional)", text: $draft.name)

                    Picker("Aggregation", selection: $draft.aggregation) {
                        ForEach(WidgetAggregation.allCases, id: \.self) { aggregation in
                            Text(aggregation.rawValue.capitalized)
                                .tag(aggregation)
                        }
                    }
                }

                Section {
                    Picker("Time Range", selection: $draft.timeRange) {
                        ForEach(WidgetDraftTimeRange.allCases, id: \.self) { range in
                            Text(range.title)
                                .tag(range)
                        }
                    }

                    if draft.timeRange == .custom {
                        DatePicker("From", selection: $draft.startDate, displayedComponents: .date)
                        DatePicker("To", selection: $draft.endDate, displayedComponents: .date)
                    }

                    Picker("Type", selection: $draft.transactionType) {
                        Text("Any").tag(nil as TransactionType?)
                        Text("Income").tag(TransactionType.income as TransactionType?)
                        Text("Expense").tag(TransactionType.expense as TransactionType?)
                    }
                    .pickerStyle(.segmented)

                    WidgetFilterPicker(title: "Categories",
                                       options: matchingCategories.map { WidgetFilterOption(id: $0.id, title: $0.name) },
                                       selection: $draft.categoryIds)
                    { id in
                        categories.first { $0.id == id }?.name ?? String(localized: "Unavailable Category")
                    }

                    WidgetFilterPicker(title: "Subcategories",
                                       options: subcategoryOptions,
                                       selection: $draft.subcategoryIds)
                    { id in
                        subcategories.first { $0.id == id }?.name ?? String(localized: "Unavailable Subcategory")
                    }

                    WidgetFilterPicker(title: "Tags",
                                       options: tags.map { WidgetFilterOption(id: $0.name, title: $0.name) },
                                       selection: $draft.tags)
                    { tag in
                        tag
                    }

                    amountField("Minimum Amount", text: $draft.minimumAmount, field: .minimum)
                    amountField("Maximum Amount", text: $draft.maximumAmount, field: .maximum)
                } header: {
                    Text("Transaction Filters")
                } footer: {
                    Text("Within each filter, any selected item can match. All configured filters must match.")
                }
            }
            .navigationTitle("Configure Value")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        dismiss()
                    }
                }

                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        onSave(draft)
                        dismiss()
                    }
                    .disabled(!draft.isValid(currency: currency))
                }

                ToolbarItemGroup(placement: .keyboard) {
                    if focusedAmount != nil {
                        Spacer()
                        Button("Done") {
                            focusedAmount = nil
                        }
                    }
                }
            }
            .onChange(of: draft.transactionType) { _, _ in
                draft.categoryIds.formIntersection(matchingCategories.map(\.id))
                draft.subcategoryIds.formIntersection(matchingSubcategories.map(\.id))
            }
            .onChange(of: draft.categoryIds) { _, _ in
                draft.subcategoryIds.formIntersection(matchingSubcategories.map(\.id))
            }
        }
    }

    private func amountField(_ title: LocalizedStringKey, text: Binding<String>, field: AmountField) -> some View {
        LabeledContent(title) {
            TextField("Any", text: text)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .focused($focusedAmount, equals: field)
        }
    }
}

private struct WidgetFilterOption<ID: Hashable>: Identifiable {
    let id: ID
    let title: String
}

private struct WidgetFilterPicker<ID: Hashable>: View {
    let title: LocalizedStringKey
    let options: [WidgetFilterOption<ID>]
    @Binding var selection: Set<ID>
    let unavailableTitle: (ID) -> String

    private var availableIDs: Set<ID> {
        Set(options.map(\.id))
    }

    private var listedOptions: [WidgetFilterOption<ID>] {
        let unavailable = selection.subtracting(availableIDs).map { id in
            WidgetFilterOption(id: id, title: unavailableTitle(id))
        }
        return options + unavailable.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    var body: some View {
        NavigationLink {
            List {
                Section {
                    selectionRow(String(localized: "Any"), selected: selection.isEmpty) {
                        selection.removeAll()
                    }

                    let ids = availableIDs
                    let allSelected = !selection.isEmpty && ids.isSubset(of: selection)
                    let bulkActionTitle: LocalizedStringKey = allSelected ? "Deselect All" : "Select All"
                    Button(bulkActionTitle) {
                        if allSelected {
                            selection.removeAll()
                        } else {
                            selection.formUnion(ids)
                        }
                    }
                    .disabled(ids.isEmpty && selection.isEmpty)
                }

                Section {
                    ForEach(listedOptions) { option in
                        let selected = selection.contains(option.id)
                        selectionRow(option.title, selected: selected) {
                            if selected {
                                selection.remove(option.id)
                            } else {
                                selection.insert(option.id)
                            }
                        }
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
        } label: {
            LabeledContent {
                if selection.isEmpty {
                    Text("Any")
                } else if selection.count == 1, let id = selection.first {
                    Text(options.first { $0.id == id }?.title ?? unavailableTitle(id))
                } else {
                    Text("\(selection.count) selected")
                }
            } label: {
                Text(title)
            }
        }
    }

    private func selectionRow(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            SelectionRow(title: title, selected: selected)
                .contentShape(Rectangle())
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
