import CoreGraphics
import Foundation
import SwiftUI
#if os(macOS)
import AppKit
#elseif os(iOS) || os(visionOS)
import UIKit
#endif

/// Design tokens for the whole app: spacing, radii, sizes, motion, type roles and surfaces.
///
/// Everything here comes from the system (text styles, semantic colours, SF Symbols); the only
/// "brand" decision is the `Tone` palette. All types are `nonisolated` so they can be read from
/// any context, including default arguments and `Sendable` view-model code.
nonisolated enum Theme {
    /// Spacing scale in points. Use these instead of literals so rhythm stays consistent.
    nonisolated enum Space {
        static let xs: CGFloat = 4
        static let s: CGFloat = 8
        static let m: CGFloat = 12
        static let l: CGFloat = 16
        static let xl: CGFloat = 24
        static let xxl: CGFloat = 32
    }

    /// Corner radii. Always draw with `style: .continuous`.
    nonisolated enum Radius {
        /// Cards and large surfaces.
        static let card: CGFloat = 20
        /// Tiles, drop zones, thumbnails, notes.
        static let control: CGFloat = 12
        /// Media inset inside a card; small chips.
        static let small: CGFloat = 8

        /// Radius for a shape nested `inset` points inside a shape of radius `outer`, so the two
        /// curves stay concentric. Never smaller than 4 pt, so nested shapes do not look square.
        static func inner(_ outer: CGFloat, inset: CGFloat) -> CGFloat {
            max(outer - inset, 4)
        }
    }

    /// Layout metrics.
    nonisolated enum Size {
        /// Smallest comfortable hit target: 44 pt on iOS, 28 pt on macOS, 60 pt on visionOS.
        static let minTarget: CGFloat = {
            #if os(macOS)
            return 28
            #elseif os(visionOS)
            return 60
            #else
            return 44
            #endif
        }()
        /// Page padding: roomier on macOS than on iOS.
        static let pagePadding: CGFloat = {
            #if os(iOS)
            return Space.l
            #else
            return Space.xl
            #endif
        }()
        /// Reading width for text-and-card pages.
        static let contentMaxWidth: CGFloat = 720
        /// Content width for dashboards and grids on wide windows.
        static let wideContentMaxWidth: CGFloat = 1100
        /// Detail panes at least this wide use their wide layout; narrower ones stack.
        static let wideLayoutMinWidth: CGFloat = 700
        /// Sidebar column widths (macOS / iPad).
        static let sidebarMin: CGFloat = 210
        static let sidebarIdeal: CGFloat = 230
        static let sidebarMax: CGFloat = 280
        /// macOS window limits.
        static let windowMin = CGSize(width: 760, height: 520)
        static let windowDefault = CGSize(width: 1100, height: 720)
        /// Hairline stroke around cards (0.5 pt reads as one device pixel on 2x displays).
        static let hairline: CGFloat = 0.5
    }

    /// Named animations. Apply them through `View.motion(_:value:)` or `Motion.resolved(_:...)`
    /// so Reduce Motion is respected.
    nonisolated enum Motion {
        /// Default state change.
        static let standard: Animation = .smooth(duration: 0.35)
        /// Small, immediate feedback (toggles, selection).
        static let quick: Animation = .snappy(duration: 0.2)
        /// Something appearing with a little life (results, completion).
        static let reveal: Animation = .spring(duration: 0.5, bounce: 0.3)
        /// Hover highlights.
        static let hover: Animation = .easeOut(duration: 0.12)

        /// `animation`, or `nil` when Reduce Motion is on. Use with `withAnimation`:
        /// `withAnimation(Theme.Motion.resolved(.snappy, reduceMotion: reduceMotion)) { … }`.
        static func resolved(_ animation: Animation, reduceMotion: Bool) -> Animation? {
            reduceMotion ? nil : animation
        }

        /// Insert/remove transition: a plain fade under Reduce Motion, otherwise fade plus a
        /// slight scale (0.96).
        static func appear(reduceMotion: Bool) -> AnyTransition {
            reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.96))
        }
    }

    /// Type roles. Text styles only, so everything scales with Dynamic Type.
    nonisolated enum Typography {
        /// Section titles.
        static let sectionHeader: Font = .title3.weight(.semibold)
        /// Big number in a `StatTile`.
        static let statValue: Font = .system(.title, design: .rounded).weight(.semibold)
            .monospacedDigit()
        /// Hero numbers and names (confidence, verdict).
        static let heroValue: Font = .system(.largeTitle, design: .rounded).weight(.bold)
        /// Numbers in logs and tables.
        static let log: Font = .callout.monospacedDigit()
    }

    /// Background surfaces. Opaque system colours on macOS/iOS; materials on visionOS, where
    /// windows are already glass.
    nonisolated enum Surface {
        /// The page behind cards. On macOS the window background is nudged 4% toward the label
        /// colour: recent macOS versions make `windowBackgroundColor` and
        /// `controlBackgroundColor` (the card fill) identical, which would leave cards
        /// separated from the page by a hairline only.
        static var page: Color {
            #if os(macOS)
            return Color(nsColor: .windowBackgroundColor).mix(with: .primary, by: 0.04)
            #elseif os(iOS)
            return Color(uiColor: .systemGroupedBackground)
            #else
            return Color.clear
            #endif
        }

        /// The fill of a card or tile that sits on `page`.
        static var card: AnyShapeStyle {
            #if os(macOS)
            return AnyShapeStyle(Color(nsColor: .controlBackgroundColor))
            #elseif os(iOS)
            return AnyShapeStyle(Color(uiColor: .secondarySystemGroupedBackground))
            #else
            return AnyShapeStyle(Material.regularMaterial)
            #endif
        }
    }
}

/// A semantic colour plus the SF Symbol that carries the same meaning, so state is never
/// communicated by colour alone. Use `color` for symbols, fills and strokes; keep text
/// `.primary` or `.secondary` (saturated text colours rarely meet contrast requirements).
nonisolated enum Tone: CaseIterable, Sendable {
    case neutral, accent, success, warning, destructive

    /// The tone's colour: secondary label, accent, green, orange or red.
    var color: Color {
        switch self {
        case .neutral: .secondary
        case .accent: .accentColor
        case .success: .green
        case .warning: .orange
        case .destructive: .red
        }
    }

    /// The SF Symbol that stands for this tone.
    var symbol: String {
        switch self {
        case .neutral: "circle"
        case .accent: "info.circle.fill"
        case .success: "checkmark.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .destructive: "xmark.octagon.fill"
        }
    }

    /// A soft tinted background for notes and pills.
    var fill: Color { color.opacity(0.14) }

    /// What VoiceOver should say for the tone's symbol; `nil` when the symbol is decoration.
    var accessibilityName: String? {
        switch self {
        case .neutral: nil
        case .accent: String(localized: "Note")
        case .success: String(localized: "Success")
        case .warning: String(localized: "Warning")
        case .destructive: String(localized: "Error")
        }
    }
}

// MARK: - Previews

private struct ThemeSwatches: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            Text("Tones").font(Theme.Typography.sectionHeader)
            ForEach(Tone.allCases, id: \.self) { tone in
                HStack(spacing: Theme.Space.m) {
                    Image(systemName: tone.symbol)
                        .foregroundStyle(tone.color)
                        .frame(width: 28)
                    Text(String(describing: tone).capitalized)
                    Spacer()
                }
                .padding(Theme.Space.m)
                .background(
                    tone.fill,
                    in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
                )
            }
            Text("Radii").font(Theme.Typography.sectionHeader)
            HStack(spacing: Theme.Space.m) {
                ForEach(
                    [Theme.Radius.card, Theme.Radius.control, Theme.Radius.small], id: \.self
                ) { radius in
                    let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
                    shape
                        .fill(Theme.Surface.card)
                        .overlay { shape.strokeBorder(.separator, lineWidth: Theme.Size.hairline) }
                        .frame(width: 72, height: 72)
                }
            }
        }
        .padding(Theme.Space.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.Surface.page)
    }
}

#Preview("Theme – light") {
    ThemeSwatches()
        .frame(width: 360, height: 520)
        .environment(\.colorScheme, .light)
}

#Preview("Theme – dark") {
    ThemeSwatches()
        .frame(width: 360, height: 520)
        .environment(\.colorScheme, .dark)
}

#Preview("Theme – AX3") {
    ThemeSwatches()
        .frame(width: 420, height: 720)
        .dynamicTypeSize(.accessibility3)
}
