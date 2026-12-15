import SwiftUI

struct TransactionTypeRowBackground: View {
    enum Position {
        case top
        case middle
        case bottom
    }

    let type: TransactionType
    let position: Position

    var body: some View {
        let tint = type == .income ? Color.green : Color.red
        let (topOpacity, bottomOpacity) = switch position {
        case .top: (0.3, 0.1)
        case .middle: (0.1, 0.01)
        case .bottom: (0.01, 0.0)
        }

        Color(uiColor: .secondarySystemGroupedBackground)
            .overlay {
                LinearGradient(colors: [tint.opacity(topOpacity), tint.opacity(bottomOpacity)],
                               startPoint: .top,
                               endPoint: .bottom)
            }
    }
}
