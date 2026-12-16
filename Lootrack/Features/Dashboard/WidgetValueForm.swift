import SwiftData
import SwiftUI

struct WidgetValueForm: View {
    private enum Field: Hashable {
        case tags, minimum, maximum
    }

    private enum CategoryFilter: Hashable {
        case categories, subcategories
    }

    @Environment(\.dismiss) private var dismiss

    let currency: Currency
    let onSave: (WidgetValueDraft) -> Void

    @Query(CategoryQueries.activeByName) private var categories: [Category]
    @Query(SubcategoryQueries.activeByName) private var subcategories: [Subcategory]
    @Query(TagQueries.byName) private var tags: [Tag]

    @State private var draft: WidgetValueDraft
    @State private var tagQuery = ""
    @State private var presentedCategoryFilter: CategoryFilter?
    @FocusState private var focusedField: Field?

    private var trimmedTagQuery: String {
        tagQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var matchingTags: [String] {
        let query = trimmedTagQuery
        return tags.map(\.name).filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) }
    }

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
                        HStack(alignment: .top, spacing: 10) {
                            dateField("From", selection: $draft.startDate)
                            dateField("To", selection: $draft.endDate)
                        }
                    }

                    Picker("Type", selection: $draft.transactionType) {
                        Text("Expense").tag(TransactionType.expense as TransactionType?)
                        Text("Income").tag(TransactionType.income as TransactionType?)
                        Text("All").tag(nil as TransactionType?)
                    }
                    .pickerStyle(.segmented)

                    categoryFilters
                    tagFilter

                    HStack(spacing: 10) {
                        amountField("Minimum Amount", text: $draft.minimumAmount, field: .minimum)
                        amountField("Maximum Amount", text: $draft.maximumAmount, field: .maximum)
                    }
                } header: {
                    Text("Transaction Filters")
                } footer: {
                    Text("Within each filter, any selected item can match. All configured filters must match.")
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if focusedField == .tags {
                    let names = matchingTags
                    if !names.isEmpty || (trimmedTagQuery.isEmpty && !draft.tags.isEmpty) {
                        tagSuggestions(names)
                    }
                }
            }
            .navigationTitle("Configure Value")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(item: $presentedCategoryFilter) { filter in
                switch filter {
                case .categories:
                    categoryPicker.selectionPage
                case .subcategories:
                    subcategoryPicker.selectionPage
                }
            }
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
            }
            .onChange(of: focusedField) { _, field in
                if field != .tags {
                    tagQuery = ""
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

    private var categoryFilters: some View {
        HStack(spacing: 10) {
            categoryPicker
            subcategoryPicker
        }
    }

    private var categoryPicker: WidgetFilterPicker<UUID> {
        WidgetFilterPicker(
            title: "Categories",
            options: matchingCategories.map { WidgetFilterOption(id: $0.id, title: $0.name) },
            selection: $draft.categoryIds,
            onOpen: { presentedCategoryFilter = .categories }
        ) { id in
            categories.first { $0.id == id }?.name ?? String(localized: "Unavailable Category")
        }
    }

    private var subcategoryPicker: WidgetFilterPicker<UUID> {
        WidgetFilterPicker(
            title: "Subcategories",
            options: subcategoryOptions,
            selection: $draft.subcategoryIds,
            onOpen: { presentedCategoryFilter = .subcategories }
        ) { id in
            subcategories.first { $0.id == id }?.name ?? String(localized: "Unavailable Subcategory")
        }
    }

    private var tagFilter: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)

                TextField("Search tags", text: $tagQuery)
                    .focused($focusedField, equals: .tags)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit { focusedField = nil }
            }
            .frame(minHeight: 32)

            if !draft.tags.isEmpty {
                FlowLayout {
                    ForEach(draft.tags.sorted(), id: \.self) { tag in
                        Chip(tag, trailingSystemImage: "xmark.circle.fill") {
                            draft.tags.remove(tag)
                        }
                        .accessibilityLabel(Text("Remove tag \(tag)"))
                    }
                }
            }
        }
    }

    private func tagSuggestions(_ names: [String]) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                if trimmedTagQuery.isEmpty {
                    let allSelected = draft.tags.isSuperset(of: names)
                    let title = allSelected ? String(localized: "Deselect All") : String(localized: "Select All")
                    Button {
                        if allSelected {
                            draft.tags.removeAll()
                        } else {
                            draft.tags.formUnion(names)
                        }
                    } label: {
                        Chip(title)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }

                ForEach(names, id: \.self) { name in
                    let isSelected = draft.tags.contains(name)
                    Button {
                        if isSelected {
                            draft.tags.remove(name)
                        } else {
                            draft.tags.insert(name)
                        }
                    } label: {
                        Chip(name, leadingSystemImage: isSelected ? "checkmark" : "tag")
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(name)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            .padding(.horizontal, 16)
        }
        .fixedSize(horizontal: false, vertical: true)
        .scrollIndicators(.hidden)
        .background(.regularMaterial)
        .accessibilityLabel("Filter by tag")
    }

    private func dateField(_ title: LocalizedStringKey, selection: Binding<Date>) -> some View {
        VStack(spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            DatePicker(title, selection: selection, displayedComponents: .date)
                .datePickerStyle(.compact)
                .labelsHidden()
        }
        .frame(maxWidth: .infinity)
    }

    private func amountField(_ title: LocalizedStringKey, text: Binding<String>, field: Field) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            TextField("Any", text: text)
                .keyboardType(.decimalPad)
                .focused($focusedField, equals: field)
                .accessibilityLabel(title)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
    let onOpen: () -> Void
    let unavailableTitle: (ID) -> String

    private var availableIDs: Set<ID> {
        Set(options.map(\.id))
    }

    private var selectionTitle: Text {
        if selection.isEmpty {
            Text(title)
        } else if selection.count == 1, let id = selection.first {
            Text(options.first { $0.id == id }?.title ?? unavailableTitle(id))
        } else {
            Text("\(selection.count) selected")
        }
    }

    private var listedOptions: [WidgetFilterOption<ID>] {
        let unavailable = selection.subtracting(availableIDs).map { id in
            WidgetFilterOption(id: id, title: unavailableTitle(id))
        }
        return options + unavailable.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    var selectionPage: some View {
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
    }

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 6) {
                selectionTitle
                    .foregroundStyle(selection.isEmpty ? .secondary : .primary)
                    .lineLimit(1)

                Spacer(minLength: 0)

                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(.quaternary, in: .rect(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(selectionTitle, isEnabled: !selection.isEmpty)
    }

    private func selectionRow(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            SelectionRow(title: title, selected: selected)
                .contentShape(Rectangle())
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
