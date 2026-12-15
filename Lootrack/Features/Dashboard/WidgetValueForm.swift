import SwiftUI

struct WidgetValueForm: View {
    @Environment(\.dismiss) private var dismiss

    let currency: Currency
    let onSave: (WidgetValueDraft) -> Void

    @State private var draft: WidgetValueDraft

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

                    Picker("Category", selection: $draft.category) {
                        Text("Any").tag("")

                        ForEach(draft.categories, id: \.self) { category in
                            Text(category).tag(category)
                        }
                    }

                    Picker("Subcategory", selection: $draft.subcategory) {
                        Text("Any").tag("")

                        ForEach(draft.subcategories, id: \.self) { subcategory in
                            Text(subcategory).tag(subcategory)
                        }
                    }
                    .disabled(draft.category.isEmpty)

                    LabeledContent("Tag") {
                        TextField("Any", text: $draft.tag)
                            .multilineTextAlignment(.trailing)
                    }

                    amountField("Minimum Amount", text: $draft.minimumAmount)
                    amountField("Maximum Amount", text: $draft.maximumAmount)
                } header: {
                    Text("Transaction Filters")
                } footer: {
                    Text("All configured filters must match. Categories and subcategories are mock options.")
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
                if !draft.categories.contains(draft.category) {
                    draft.category = ""
                    draft.subcategory = ""
                }
            }
            .onChange(of: draft.category) { _, _ in
                if !draft.subcategories.contains(draft.subcategory) {
                    draft.subcategory = ""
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
