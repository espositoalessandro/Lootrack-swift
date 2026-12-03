import SwiftUI

struct TransactionAmountInput: View {
    @Binding var draft: TransactionDraft

    let focus: FocusState<TransactionFormField?>.Binding

    @Environment(\.locale)
    private var locale

    @State private var isCurrencyPickerPresented = false
    @State private var fieldBeforePicker: TransactionFormField?

    private var currency: Currency {
        draft.currency ?? .euro
    }

    private var hasInvalidAmount: Bool {
        !draft.amount.isEmpty && draft.parsedAmount == nil
    }

    private var precisionMessage: Text {
        Text("Enter a new amount for \(currency.code).")
    }

    var body: some View {
        VStack(spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                amountButton
                currencyButton
            }
            .monospacedDigit()

            if hasInvalidAmount {
                precisionMessage
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 100)
        .background {
            TextField("", text: $draft.keypadDigits)
                .keyboardType(.numberPad)
                .focused(focus, equals: .amount)
                .frame(width: 1, height: 1)
                .opacity(0.01)
                .accessibilityHidden(true)
        }
    }

    private var amountButton: some View {
        let parts = draft.amount.split(separator: ".", maxSplits: 1)
        let whole = parts.first.map(String.init) ?? "0"
        let enteredFraction = parts.count == 2 ? String(parts[1]) : ""
        let fraction = enteredFraction + String(repeating: "0", count: max(0, currency.fractionDigits - enteredFraction.count))

        return Button {
            focus.wrappedValue = .amount
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(whole)
                    .font(.system(size: 56, weight: .semibold, design: .rounded))

                if !fraction.isEmpty {
                    Text(locale.decimalSeparator ?? ".")
                        .font(.system(size: 40, weight: .medium, design: .rounded))

                    Text(fraction)
                        .font(.system(size: 40, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Amount")
        .accessibilityValue(accessibleAmount)
        .accessibilityHint(hasInvalidAmount ? precisionMessage : Text(""))
    }

    private var accessibleAmount: String {
        if hasInvalidAmount {
            return "\(draft.amount) \(currency.code)"
        }
        return currency.formattedAmount(draft.parsedAmount ?? 0, locale: locale)
    }

    private var currencyButton: some View {
        Button {
            fieldBeforePicker = focus.wrappedValue
            focus.wrappedValue = nil
            isCurrencyPickerPresented = true
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(currency.symbol(locale: locale))
                    .font(.system(size: 24, weight: .medium, design: .rounded))

                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
            }
            .foregroundStyle(Color.accentColor)
            .padding(.horizontal, 6)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Currency")
        .accessibilityValue(currency.code)
        .popover(isPresented: $isCurrencyPickerPresented) {
            TransactionCurrencyPicker(selection: currency) { selected in
                draft.selectCurrency(selected)
                if hasInvalidAmount {
                    fieldBeforePicker = .amount
                }
                isCurrencyPickerPresented = false
            }
            .presentationCompactAdaptation(.popover)
            .onDisappear {
                focus.wrappedValue = fieldBeforePicker
                fieldBeforePicker = nil
            }
        }
    }
}
