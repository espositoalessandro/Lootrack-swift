import SwiftData
import SwiftUI

struct WidgetValueForm: View {
    @Environment(\.dismiss) private var dismiss

    let currency: Currency
    let onSave: (WidgetValueDraft) -> Void

    @Query(CategoryQueries.activeByName) private var categories: [Category]
    @Query(SubcategoryQueries.activeByName) private var subcategories: [Subcategory]
    @Query(TagQueries.byName) private var tags: [Tag]

    @State private var draft: WidgetValueDraft

    private var matchingCategories: [Category] {
        categories.filter { draft.transactionType == nil || $0.type == draft.transactionType }
    }

    private var matchingSubcategories: [Subcategory] {
        guard let categoryId = draft.categoryId else { return [] }
        return subcategories.filter { $0.categoryId == categoryId }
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

                    Picker("Category", selection: $draft.categoryId) {
                        Text("Any").tag(nil as UUID?)

                        if let categoryId = draft.categoryId,
                           !matchingCategories.contains(where: { $0.id == categoryId })
                        {
                            Text("Unavailable Category").tag(Optional(categoryId))
                        }

                        ForEach(matchingCategories, id: \.id) { category in
                            Text(category.name).tag(Optional(category.id))
                        }
                    }

                    Picker("Subcategory", selection: $draft.subcategoryId) {
                        Text("Any").tag(nil as UUID?)

                        if let subcategoryId = draft.subcategoryId,
                           !matchingSubcategories.contains(where: { $0.id == subcategoryId })
                        {
                            Text("Unavailable Subcategory").tag(Optional(subcategoryId))
                        }

                        ForEach(matchingSubcategories, id: \.id) { subcategory in
                            Text(subcategory.name).tag(Optional(subcategory.id))
                        }
                    }
                    .disabled(draft.categoryId == nil)

                    Picker("Tag", selection: $draft.tag) {
                        Text("Any").tag("")

                        if !draft.tag.isEmpty, !tags.contains(where: { $0.name == draft.tag }) {
                            Text(draft.tag).tag(draft.tag)
                        }

                        ForEach(tags, id: \.name) { tag in
                            Text(tag.name).tag(tag.name)
                        }
                    }

                    amountField("Minimum Amount", text: $draft.minimumAmount)
                    amountField("Maximum Amount", text: $draft.maximumAmount)
                } header: {
                    Text("Transaction Filters")
                } footer: {
                    Text("All configured filters must match.")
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
            }
            .onChange(of: draft.transactionType) { _, _ in
                if let categoryId = draft.categoryId,
                   !matchingCategories.contains(where: { $0.id == categoryId })
                {
                    draft.categoryId = nil
                    draft.subcategoryId = nil
                }
            }
            .onChange(of: draft.categoryId) { _, _ in
                if let subcategoryId = draft.subcategoryId,
                   !matchingSubcategories.contains(where: { $0.id == subcategoryId })
                {
                    draft.subcategoryId = nil
                }
            }
        }
    }

    private func amountField(_ title: LocalizedStringKey, text: Binding<String>) -> some View {
        LabeledContent(title) {
            TextField("Any", text: text)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
        }
    }
}
