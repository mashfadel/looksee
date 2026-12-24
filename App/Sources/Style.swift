import SwiftUI

extension Color {
    /// The one accent: a highlighter marking what you were looking for.
    static let marker = Color(.displayP3, red: 1, green: 0.80, blue: 0.16)
}

/// The logo: a wall of images with the one you wanted lit up.
struct LogoMark: View {
    var isLit = true

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            let gap = side * 0.055, tall = side * 0.44
            let wide = side * 0.59, narrow = side - gap - wide
            GlassEffectContainer(spacing: 0) {
                VStack(spacing: gap) {
                    HStack(spacing: gap) {
                        tile(wide, tall)
                        tile(narrow, tall)
                    }
                    HStack(spacing: gap) {
                        tile(narrow, tall)
                        tile(wide, tall, tint: isLit ? .marker : nil)
                            .shadow(color: .marker.opacity(isLit ? 0.45 : 0), radius: side * 0.12)
                    }
                }
            }
            .frame(width: side, height: side)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }

    private func tile(_ width: CGFloat, _ height: CGFloat, tint: Color? = nil) -> some View {
        Color.clear
            .frame(width: width, height: height)
            .glassEffect(.regular.tint(tint), in: .rect(cornerRadius: height * 0.28, style: .continuous))
    }
}
