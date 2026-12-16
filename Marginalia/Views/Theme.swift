import SwiftUI
import UIKit

extension MarkColor {
    var uiColor: UIColor {
        switch self {
        case .yellow: UIColor(red: 1.00, green: 0.83, blue: 0.24, alpha: 1)
        case .green: UIColor(red: 0.42, green: 0.80, blue: 0.47, alpha: 1)
        case .blue: UIColor(red: 0.38, green: 0.62, blue: 0.98, alpha: 1)
        case .pink: UIColor(red: 0.96, green: 0.50, blue: 0.70, alpha: 1)
        case .orange: UIColor(red: 0.98, green: 0.62, blue: 0.30, alpha: 1)
        }
    }

    var color: Color { Color(uiColor: uiColor) }

    var name: String { rawValue.capitalized }
}

/// The one-line pill used for floating toolbars.
struct FloatingBar<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 10) { content }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(.separator.opacity(0.5)))
            .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
    }
}

struct ColorDot: View {
    let color: MarkColor
    var size: CGFloat = 22
    var selected = false

    var body: some View {
        Circle()
            .fill(color.color)
            .frame(width: size, height: size)
            .overlay(Circle().strokeBorder(.primary.opacity(selected ? 0.8 : 0.15), lineWidth: selected ? 2 : 1))
            .accessibilityLabel(color.name)
    }
}
