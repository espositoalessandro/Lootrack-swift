import SwiftUI

struct BuiltInWidgetDateRangeSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var from: Date
    @State private var to: Date
    @State private var showSaveError = false

    let onSave: (ClosedRange<Date>?) throws -> Void

    init(dateRange: ClosedRange<Date>, onSave: @escaping (ClosedRange<Date>?) throws -> Void) {
        let calendar = TransactionDate.calendar
        _from = State(initialValue: calendar.startOfDay(for: dateRange.lowerBound))
        _to = State(initialValue: calendar.startOfDay(for: dateRange.upperBound))
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("From", selection: $from, in: ...to, displayedComponents: .date)
                    DatePicker("To", selection: $to, in: from..., displayedComponents: .date)
                }

                Section {
                    Button("Reset to All Time") {
                        save(nil)
                    }
                }
            }
            .environment(\.calendar, TransactionDate.calendar)
            .environment(\.timeZone, TransactionDate.timeZone)
            .navigationTitle("Custom Data Range")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save(from ... to) }
                }
            }
            .alert("Dashboard Change Failed", isPresented: $showSaveError) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("The dashboard change could not be saved. Try again.")
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func save(_ range: ClosedRange<Date>?) {
        do {
            try onSave(range)
            dismiss()
        } catch {
            showSaveError = true
        }
    }
}
