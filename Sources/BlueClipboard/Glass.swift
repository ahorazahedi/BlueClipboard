import SwiftUI

/// Liquid Glass on macOS 26 and later, standard materials before that.
/// Glass is only for floating controls. Lists and other content stay on standard materials.
extension View {
    @ViewBuilder func glassSurface(_ shape: some InsettableShape) -> some View {
        if #available(macOS 26, *) {
            glassEffect(.regular, in: shape)
        } else {
            background(.regularMaterial, in: shape).overlay(shape.strokeBorder(.primary.opacity(0.12)))
        }
    }

    /// A bar that floats over scrolling content, which blurs and fades beneath it.
    @ViewBuilder func floatingBar(_ edge: VerticalEdge, @ViewBuilder content: () -> some View) -> some View {
        if #available(macOS 26, *) {
            safeAreaBar(edge: edge, spacing: 0, content: content)
        } else {
            safeAreaInset(edge: edge, spacing: 0) { content().background(.bar) }
        }
    }
}
