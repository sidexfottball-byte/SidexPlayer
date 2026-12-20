import SwiftUI

enum Theme {
    static let paper = Color(red: 0.925, green: 0.875, blue: 0.785)
    static let paperDeep = Color(red: 0.835, green: 0.755, blue: 0.635)
    static let ink = Color(red: 0.085, green: 0.075, blue: 0.07)
    static let red = Color(red: 0.74, green: 0.21, blue: 0.16)
    static let inkSoft = Color(red: 0.085, green: 0.075, blue: 0.07).opacity(0.55)

    // Colours that follow the light / dark theme.
    private static func dynamic(_ light: UIColor, _ dark: UIColor) -> Color {
        Color(UIColor { $0.userInterfaceStyle == .dark ? dark : light })
    }
    static let bg = dynamic(UIColor(red: 0.925, green: 0.875, blue: 0.785, alpha: 1),
                            UIColor(red: 0.10, green: 0.09, blue: 0.085, alpha: 1))
    static let bgDeep = dynamic(UIColor(red: 0.835, green: 0.755, blue: 0.635, alpha: 1),
                                UIColor(red: 0.05, green: 0.045, blue: 0.04, alpha: 1))
    static let fg = dynamic(UIColor(red: 0.085, green: 0.075, blue: 0.07, alpha: 1),
                            UIColor(red: 0.925, green: 0.875, blue: 0.785, alpha: 1))
    static let fgSoft = dynamic(UIColor(red: 0.085, green: 0.075, blue: 0.07, alpha: 0.55),
                                UIColor(red: 0.925, green: 0.875, blue: 0.785, alpha: 0.55))
    static let glow = dynamic(UIColor(white: 1, alpha: 0.55), UIColor(white: 1, alpha: 0.05))
}

/// The SD brush mark with its red diamond.
struct SDMark: View {
    var size: CGFloat
    var ink: Color = Theme.fg
    var diamond: Bool = true

    var body: some View {
        ZStack {
            Image("SDGlyph").resizable().renderingMode(.template).foregroundStyle(ink)
            if diamond { Image("SDDiamond").resizable() }
        }
        .frame(width: size, height: size)
    }
}

struct Wordmark: View {
    var height: CGFloat
    var color: Color = Theme.ink

    var body: some View {
        Image("SidexWordmark").resizable().renderingMode(.template).scaledToFit()
            .foregroundStyle(color)
            .frame(height: height)
    }
}

/// Small brand lockup for the navigation bar.
struct BrandTitle: View {
    var body: some View {
        SDMark(size: 32)
    }
}

/// Large screen heading under the brand bar.
struct ScreenHeader: View {
    let title: String
    var subtitle: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 34, weight: .heavy, design: .rounded))
                .foregroundStyle(Theme.fg)
            if let subtitle {
                Text(subtitle).font(.subheadline).foregroundStyle(Theme.fgSoft)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets(top: 4, leading: 20, bottom: 4, trailing: 20))
    }
}

/// Warm paper background with a faint brush mark and a red glow.
struct AppBackground: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Theme.bg, Theme.bgDeep], startPoint: .top, endPoint: .bottom)
            Circle()
                .fill(Theme.red.opacity(0.22))
                .frame(width: 320, height: 320)
                .blur(radius: 90)
                .offset(x: 140, y: -260)
            Circle()
                .fill(Theme.glow)
                .frame(width: 360, height: 360)
                .blur(radius: 100)
                .offset(x: -150, y: 120)
            SDMark(size: 420, ink: Theme.fg.opacity(0.05), diamond: false)
                .opacity(0.9)
                .offset(x: 90, y: 160)
                .rotationEffect(.degrees(-8))
        }
        .ignoresSafeArea()
    }
}

/// Apple-style glass: Liquid Glass on iOS 26, frosted material with a light rim before that.
struct GlassBackground<S: InsettableShape>: ViewModifier {
    let shape: S
    var tint: Color? = nil

    @ViewBuilder
    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            content.glassEffect(tint.map { Glass.regular.tint($0) } ?? .regular, in: shape)
        } else {
            fallback(content)
        }
        #else
        fallback(content)
        #endif
    }

    private func fallback(_ content: Content) -> some View {
        content
            .background {
                ZStack {
                    shape.fill(.ultraThinMaterial)
                    if let tint { shape.fill(tint.opacity(0.25)) }
                    shape.fill(LinearGradient(colors: [Color.white.opacity(0.28), Color.white.opacity(0.02)],
                                              startPoint: .topLeading, endPoint: .bottomTrailing))
                }
            }
            .overlay {
                shape.strokeBorder(
                    LinearGradient(colors: [Color.white.opacity(0.85), Color.white.opacity(0.12), Color.white.opacity(0.45)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    lineWidth: 1)
            }
            .shadow(color: Color.black.opacity(0.12), radius: 14, x: 0, y: 8)
    }
}

extension View {
    func glass(cornerRadius: CGFloat = 22, tint: Color? = nil) -> some View {
        modifier(GlassBackground(shape: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous), tint: tint))
    }

    func glassCapsule(tint: Color? = nil) -> some View {
        modifier(GlassBackground(shape: Capsule(), tint: tint))
    }

    func glassCircle(tint: Color? = nil) -> some View {
        modifier(GlassBackground(shape: Circle(), tint: tint))
    }

    /// Row in a list that sits on the paper background as a glass card.
    func glassRow() -> some View {
        self
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .glass(cornerRadius: 18)
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
    }

    /// Paper background and brand bar for a tab's list.
    func brandedList() -> some View {
        self
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(AppBackground())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) { BrandTitle() }
            }
    }
}
