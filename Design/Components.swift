import CoreGraphics
import Foundation
import SwiftUI

// MARK: - Page and surfaces

/// The scrolling page container for a screen: page background, centred content column of at
/// most `maxWidth`, and platform page padding (24 pt on macOS, 16 pt on iOS).
///
/// The content is placed in a leading-aligned `VStack` with `Theme.Space.xl` between children,
/// so a screen is just a list of sections:
///
///     Screen { SectionHeader("Dataset"); Card { … } }
///
/// Pass `Theme.Size.wideContentMaxWidth` for dashboards and grids.
struct Screen<Content: View>: View {
    private let maxWidth: CGFloat
    private let content: Content

    init(
        maxWidth: CGFloat = Theme.Size.contentMaxWidth,
        @ViewBuilder content: () -> Content
    ) {
        self.maxWidth = maxWidth
        self.content = content()
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.xl) {
                content
            }
            .padding(Theme.Size.pagePadding)
            .frame(maxWidth: maxWidth)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background { Theme.Surface.page.ignoresSafeArea() }
    }
}

/// An opaque grouped surface (radius 20, hairline border). Content cards are never glass; glass
/// is reserved for floating chrome (see `floatingSurface`).
///
/// Children are stacked leading-aligned with `Theme.Space.m` between them; the card always
/// fills the available width.
struct Card<Content: View>: View {
    private let padding: CGFloat
    private let content: Content

    init(padding: CGFloat = Theme.Space.l, @ViewBuilder content: () -> Content) {
        self.padding = padding
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            content
        }
        .padding(padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
    }
}

// MARK: - Headings and empty states

/// A section title with optional subtitle, symbol and trailing accessory (a menu, a button).
/// The title and subtitle read as one VoiceOver heading; the accessory stays separately
/// reachable. At accessibility text sizes the accessory moves below the title.
struct SectionHeader<Accessory: View>: View {
    private let title: LocalizedStringKey
    private let subtitle: String?
    private let systemImage: String?
    private let accessory: Accessory
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(
        _ title: LocalizedStringKey,
        subtitle: String? = nil,
        systemImage: String? = nil,
        @ViewBuilder accessory: () -> Accessory
    ) {
        self.title = title
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.accessory = accessory()
    }

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.Space.s))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Theme.Space.m))
        layout {
            heading.frame(maxWidth: .infinity, alignment: .leading)
            accessory
        }
    }

    private var heading: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(Theme.Typography.sectionHeader)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Theme.Typography.sectionHeader)
                if let subtitle {
                    Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

extension SectionHeader where Accessory == EmptyView {
    init(_ title: LocalizedStringKey, subtitle: String? = nil, systemImage: String? = nil) {
        self.init(title, subtitle: subtitle, systemImage: systemImage) { EmptyView() }
    }
}

/// A full "nothing here yet" panel built on `ContentUnavailableView`: symbol, title, optional
/// explanation and actions. Style the primary action with `appPrimaryButton()`.
struct EmptyState<Actions: View>: View {
    private let title: LocalizedStringKey
    private let systemImage: String
    private let message: LocalizedStringKey?
    private let actions: Actions

    init(
        _ title: LocalizedStringKey,
        systemImage: String,
        message: LocalizedStringKey? = nil,
        @ViewBuilder actions: () -> Actions
    ) {
        self.title = title
        self.systemImage = systemImage
        self.message = message
        self.actions = actions()
    }

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: systemImage)
        } description: {
            if let message { Text(message) }
        } actions: {
            actions
        }
        .padding(.vertical, Theme.Space.xl)
    }
}

extension EmptyState where Actions == EmptyView {
    init(_ title: LocalizedStringKey, systemImage: String, message: LocalizedStringKey? = nil) {
        self.init(title, systemImage: systemImage, message: message) { EmptyView() }
    }
}

// MARK: - Values and status

/// A single headline number on an opaque tile: small title, big rounded monospaced value, and
/// an optional caption ("Best 93.0%"). Title, value and caption read as one VoiceOver element.
///
/// Pass `numeric` (the value as a number) to get the rolling-digits transition when it changes.
/// A non-neutral `tone` tints the symbol; with no `systemImage` it shows the tone's own symbol.
struct StatTile: View {
    private let title: LocalizedStringKey
    private let value: String
    private let numeric: Double?
    private let caption: String?
    private let symbol: String?
    private let tone: Tone

    init(
        _ title: LocalizedStringKey,
        value: String,
        numeric: Double? = nil,
        caption: String? = nil,
        systemImage: String? = nil,
        tone: Tone = .neutral
    ) {
        self.title = title
        self.value = value
        self.numeric = numeric
        self.caption = caption
        self.symbol = systemImage ?? (tone == .neutral ? nil : tone.symbol)
        self.tone = tone
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Space.xs) {
                Text(title).font(.subheadline).foregroundStyle(.secondary)
                Spacer(minLength: Theme.Space.xs)
                if let symbol {
                    Image(systemName: symbol)
                        .font(.subheadline)
                        .foregroundStyle(tone.color)
                        .accessibilityHidden(true)
                }
            }
            Text(value)
                .font(Theme.Typography.statValue)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .contentTransition(transition)
                .motion(value: value)
            if let caption {
                Text(caption).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(Theme.Space.m)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .cardSurface(radius: Theme.Radius.control)
        .accessibilityElement(children: .combine)
    }

    private var transition: ContentTransition {
        numeric.map { ContentTransition.numericText(value: $0) } ?? .identity
    }
}

/// A small capsule label for a state ("Best", "Ignored"). A non-neutral `tone` adds the tone's
/// symbol, so the state is not carried by colour alone.
struct StatusPill: View {
    private let text: LocalizedStringKey
    private let symbol: String?
    private let tone: Tone

    init(_ text: LocalizedStringKey, systemImage: String? = nil, tone: Tone = .neutral) {
        self.text = text
        self.symbol = systemImage ?? (tone == .neutral ? nil : tone.symbol)
        self.tone = tone
    }

    var body: some View {
        HStack(spacing: Theme.Space.xs) {
            if let symbol {
                Image(systemName: symbol)
                    .foregroundStyle(tone.color)
                    .accessibilityHidden(true)
            }
            Text(text)
        }
        .font(.caption.weight(.medium))
        .padding(.horizontal, 10)
        .padding(.vertical, Theme.Space.xs)
        .background(tone.fill, in: Capsule())
        .accessibilityElement(children: .combine)
    }
}

/// A persistent, non-dismissible explanation: a tinted rounded rectangle with a tone symbol and
/// wrapping text ("Training is running. Stop it to change the dataset."). VoiceOver announces
/// the tone ("Warning") before the message when the tone is not neutral.
struct InlineNote: View {
    private let message: LocalizedStringKey
    private let tone: Tone
    private let symbol: String

    init(_ message: LocalizedStringKey, tone: Tone = .neutral, systemImage: String? = nil) {
        self.message = message
        self.tone = tone
        self.symbol = systemImage ?? (tone == .neutral ? "info.circle" : tone.symbol)
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s) {
            symbolImage
            Text(message)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.subheadline)
        .padding(Theme.Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            tone.fill,
            in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
        )
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var symbolImage: some View {
        let image = Image(systemName: symbol).foregroundStyle(tone.color)
        if let name = tone.accessibilityName {
            image.accessibilityLabel(name)
        } else {
            image.accessibilityHidden(true)
        }
    }
}

/// One requirement in a checklist: a symbol for its state, a title and optional detail. The row
/// reads as one VoiceOver element that starts with the state ("Met, 2 or more classes").
///
/// `unmet` is a hollow circle rather than an error: requirements guide the user, they do not
/// scold. `info` is neutral context that never blocks anything.
struct ReadinessRow: View {
    /// The state of a requirement.
    nonisolated enum State: Equatable, Sendable {
        case met, unmet, info, warning

        fileprivate var symbol: String {
            switch self {
            case .met: "checkmark.circle.fill"
            case .unmet: "circle"
            case .info: "info.circle"
            case .warning: "exclamationmark.triangle.fill"
            }
        }

        fileprivate var color: Color {
            switch self {
            case .met: .green
            case .unmet: .secondary
            case .info: .secondary
            case .warning: .orange
            }
        }

        fileprivate var spokenName: String {
            switch self {
            case .met: String(localized: "Met")
            case .unmet: String(localized: "Not met")
            case .info: String(localized: "Note")
            case .warning: String(localized: "Warning")
            }
        }
    }

    private let title: LocalizedStringKey
    private let state: State
    private let detail: String?
    /// Width of the symbol column; the symbols differ in width, the titles must not.
    @ScaledMetric(relativeTo: .body) private var symbolWidth: CGFloat = 22

    init(_ title: LocalizedStringKey, state: State, detail: String? = nil) {
        self.title = title
        self.state = state
        self.detail = detail
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s) {
            Image(systemName: state.symbol)
                .foregroundStyle(state.color)
                .contentTransition(.symbolEffect(.replace))
                .motion(Theme.Motion.quick, value: state)
                .frame(width: symbolWidth)
                .accessibilityLabel(state.spokenName)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fixedSize(horizontal: false, vertical: true)
                if let detail {
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Progress and charts

/// A circular progress ring with an optional centre label.
///
/// `value` is a fraction from 0 to 1; `nil` shows an indeterminate spinner inside the track.
/// The diameter and line width scale with Dynamic Type; pass `size` instead of `.frame` to
/// choose the base diameter (default 56 pt). VoiceOver reads the centre label followed by the
/// percentage; put `.accessibilityLabel(…)` on the ring to replace the label.
struct ProgressRing<Center: View>: View {
    private let value: Double?
    private let tone: Tone
    private let center: Center
    @ScaledMetric(relativeTo: .title) private var diameter: CGFloat = 56
    @ScaledMetric(relativeTo: .title) private var lineWidth: CGFloat = 3

    init(
        value: Double?,
        lineWidth: CGFloat = 3,
        size: CGFloat = 56,
        tone: Tone = .accent,
        @ViewBuilder label: () -> Center
    ) {
        self.value = value
        self.tone = tone
        self.center = label()
        _diameter = ScaledMetric(wrappedValue: size, relativeTo: .title)
        _lineWidth = ScaledMetric(wrappedValue: lineWidth, relativeTo: .title)
    }

    var body: some View {
        ZStack {
            Circle()
                .inset(by: lineWidth / 2)
                .stroke(.quaternary, lineWidth: lineWidth)
            if let fraction {
                Circle()
                    .inset(by: lineWidth / 2)
                    .trim(from: 0, to: fraction)
                    .stroke(tone.color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .opacity(fraction > 0 ? 1 : 0)
            } else {
                ProgressView()
                    .progressViewStyle(.circular)
                    .controlSize(diameter < 28 ? .mini : .small)
            }
            center
        }
        .frame(width: diameter, height: diameter)
        .motion(value: fraction)
        .accessibilityElement(children: .combine)
        .accessibilityValue(spokenValue)
    }

    private var fraction: Double? { value.map { min(max($0, 0), 1) } }

    private var spokenValue: String {
        guard let fraction else { return String(localized: "In progress") }
        return fraction.formatted(.percent.precision(.fractionLength(0)))
    }
}

extension ProgressRing where Center == EmptyView {
    init(
        value: Double?,
        lineWidth: CGFloat = 3,
        size: CGFloat = 56,
        tone: Tone = .accent
    ) {
        self.init(value: value, lineWidth: lineWidth, size: size, tone: tone) { EmptyView() }
    }
}

/// A horizontal capsule meter showing `value` (0 to 1) of the full width. The fill grows from
/// the leading edge (so it mirrors in right-to-left layouts). VoiceOver reads the percentage.
struct MeterBar: View {
    private let value: Double
    private let tone: Tone
    private let height: CGFloat

    init(value: Double, tone: Tone = .accent, height: CGFloat = 8) {
        self.value = value
        self.tone = tone
        self.height = height
    }

    var body: some View {
        Capsule()
            .fill(.quaternary)
            .frame(height: height)
            .overlay(alignment: .leading) {
                GeometryReader { proxy in
                    Capsule()
                        .fill(tone.color)
                        .frame(width: proxy.size.width * fraction)
                }
            }
            .motion(value: fraction)
            .accessibilityElement(children: .ignore)
            .accessibilityValue(fraction.formatted(.percent.precision(.fractionLength(0))))
    }

    private var fraction: Double { min(max(value, 0), 1) }
}

/// A card with a title, optional subtitle and a chart-sized content area. The content height is
/// `height` points at the default text size and grows with Dynamic Type, so axis labels keep
/// their room. Give the chart its own accessibility description (`accessibilityChartDescriptor`).
struct ChartCard<Content: View>: View {
    private let title: LocalizedStringKey
    private let subtitle: String?
    private let content: Content
    @ScaledMetric(relativeTo: .body) private var height: CGFloat = 180

    init(
        _ title: LocalizedStringKey,
        subtitle: String? = nil,
        height: CGFloat = 180,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.subtitle = subtitle
        self.content = content()
        _height = ScaledMetric(wrappedValue: height, relativeTo: .body)
    }

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                if let subtitle {
                    Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            content.frame(height: height)
        }
    }
}

/// An adaptive grid: as many columns as fit with each at least `minimum` points wide (scaled
/// with Dynamic Type, so tiles reflow to one column at accessibility sizes).
struct TileGrid<Content: View>: View {
    private let spacing: CGFloat
    private let content: Content
    @ScaledMetric(relativeTo: .body) private var minimum: CGFloat = 120

    init(
        minimum: CGFloat = 120,
        spacing: CGFloat = Theme.Space.m,
        @ViewBuilder content: () -> Content
    ) {
        self.spacing = spacing
        self.content = content()
        _minimum = ScaledMetric(wrappedValue: minimum, relativeTo: .body)
    }

    var body: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: minimum), spacing: spacing, alignment: .top)],
            alignment: .leading,
            spacing: spacing
        ) {
            content
        }
    }
}

// MARK: - Buttons

/// A borderless SF Symbol button that is secondary-coloured until hovered (the pointer cue on
/// macOS and iPad). It meets the minimum hit target and carries a tooltip (`help`) and a
/// VoiceOver `label`.
struct HoverIconButton: View {
    let systemImage: String
    let hoverColor: Color
    let label: String
    let help: String
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .imageScale(.large)
                .foregroundStyle(isHovering ? hoverColor : .secondary)
                .frame(minWidth: Theme.Size.minTarget, minHeight: Theme.Size.minTarget)
                .contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .onHover { isHovering = $0 }
        .motion(Theme.Motion.hover, value: isHovering)
        .help(help)
        .accessibilityLabel(label)
    }
}

// MARK: - View modifiers

extension View {
    /// The card fill with a hairline border, clipped to a continuous rounded rectangle.
    func cardSurface(radius: CGFloat = Theme.Radius.card) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background(Theme.Surface.card, in: shape)
            .overlay { shape.strokeBorder(.separator, lineWidth: Theme.Size.hairline) }
    }

    /// A recessed fill (`.quaternary`) for thumbnails, wells and placeholders.
    func insetSurface(radius: CGFloat = Theme.Radius.control) -> some View {
        background(.quaternary, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
    }

    /// Floating chrome (status capsule, overlay buttons, drop labels): Liquid Glass on
    /// macOS 26 / iOS 26, otherwise a regular material with a hairline border and a soft
    /// shadow. Never use it on content cards or inside another glass element; group adjacent
    /// glass in a `GlassEffectContainer`. `tint` adds a colour wash; `interactive` makes the
    /// glass react to touch and pointer (macOS 26 / iOS 26 only).
    func floatingSurface<S: Shape>(
        in shape: S,
        tint: Color? = nil,
        interactive: Bool = false
    ) -> some View {
        modifier(FloatingSurface(shape: shape, tint: tint, interactive: interactive))
    }

    /// `floatingSurface(in:tint:interactive:)` in a capsule.
    func floatingSurface(tint: Color? = nil, interactive: Bool = false) -> some View {
        floatingSurface(in: Capsule(), tint: tint, interactive: interactive)
    }

    /// The one prominent button of a screen: `.glassProminent` on macOS 26 / iOS 26, otherwise
    /// `.borderedProminent`, always capsule-shaped. Add `.controlSize(.large)` for hero calls to
    /// action. Use at most one per screen.
    func appPrimaryButton() -> some View {
        modifier(AppButtonStyle(kind: .primary))
    }

    /// A secondary button: `.glass` on macOS 26 / iOS 26, otherwise `.bordered`, capsule-shaped.
    func appSecondaryButton() -> some View {
        modifier(AppButtonStyle(kind: .secondary))
    }

    /// A destructive button: a red-tinted secondary button. Pair with `Button(role: .destructive)`
    /// and a confirmation for anything that cannot be undone.
    func appDestructiveButton() -> some View {
        modifier(AppButtonStyle(kind: .destructive))
    }

    /// Highlights a drop target while `isTargeted` is true: a dashed accent outline and a 12%
    /// accent wash over the view (the dashes keep the cue visible without colour). With a
    /// `title` (and optional `systemImage`) a centred label appears on a floating surface.
    /// Reduce Motion swaps the animation for a short cross-fade.
    func dropTarget(
        isTargeted: Bool,
        title: LocalizedStringKey? = nil,
        systemImage: String? = nil,
        radius: CGFloat = Theme.Radius.card
    ) -> some View {
        modifier(
            DropTargetHighlight(
                isTargeted: isTargeted, title: title, systemImage: systemImage, radius: radius
            )
        )
    }

    /// `animation(_:value:)` that turns itself off when Reduce Motion is enabled.
    func motion<V: Equatable>(
        _ animation: Animation = Theme.Motion.standard,
        value: V
    ) -> some View {
        modifier(ReducedMotionAnimation(animation: animation, value: value))
    }
}

private struct ReducedMotionAnimation<V: Equatable>: ViewModifier {
    let animation: Animation
    let value: V
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.animation(reduceMotion ? nil : animation, value: value)
    }
}

private struct FloatingSurface<S: Shape>: ViewModifier {
    let shape: S
    let tint: Color?
    let interactive: Bool

    func body(content: Content) -> some View {
        #if !os(visionOS)
        if #available(macOS 26, iOS 26, *) {
            content.glassEffect(glass, in: shape)
        } else {
            materialFallback(content)
        }
        #else
        materialFallback(content)
        #endif
    }

    #if !os(visionOS)
    @available(macOS 26, iOS 26, *)
    private var glass: Glass {
        var glass = Glass.regular
        if let tint { glass = glass.tint(tint) }
        if interactive { glass = glass.interactive() }
        return glass
    }
    #endif

    /// Pre-glass look: regular material, hairline border, soft shadow.
    private func materialFallback(_ content: Content) -> some View {
        content
            .background(.regularMaterial, in: shape)
            .overlay {
                if let tint { shape.fill(tint.opacity(0.12)) }
            }
            .overlay { shape.stroke(.separator, lineWidth: Theme.Size.hairline) }
            .shadow(color: .black.opacity(0.10), radius: 8, y: 2)
    }
}

private struct AppButtonStyle: ViewModifier {
    enum Kind { case primary, secondary, destructive }
    let kind: Kind

    func body(content: Content) -> some View {
        #if !os(visionOS)
        if #available(macOS 26, iOS 26, *) {
            glassStyle(content)
        } else {
            borderedStyle(content)
        }
        #else
        borderedStyle(content)
        #endif
    }

    #if !os(visionOS)
    @available(macOS 26, iOS 26, *)
    @ViewBuilder private func glassStyle(_ content: Content) -> some View {
        switch kind {
        case .primary: content.buttonStyle(.glassProminent)
        case .secondary: content.buttonStyle(.glass)
        case .destructive: content.buttonStyle(.glass).tint(.red)
        }
    }
    #endif

    @ViewBuilder private func borderedStyle(_ content: Content) -> some View {
        switch kind {
        case .primary: content.buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
        case .secondary: content.buttonStyle(.bordered).buttonBorderShape(.capsule)
        case .destructive: content.buttonStyle(.bordered).buttonBorderShape(.capsule).tint(.red)
        }
    }
}

private struct DropTargetHighlight: ViewModifier {
    let isTargeted: Bool
    let title: LocalizedStringKey?
    let systemImage: String?
    let radius: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .overlay {
                if isTargeted {
                    highlight.transition(.opacity)
                }
            }
            .animation(
                reduceMotion ? .easeInOut(duration: 0.15) : Theme.Motion.quick,
                value: isTargeted
            )
    }

    private var highlight: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return ZStack {
            shape.fill(Color.accentColor.opacity(0.12))
            shape.strokeBorder(
                Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [8, 6])
            )
            if title != nil || systemImage != nil {
                label
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var label: some View {
        VStack(spacing: Theme.Space.s) {
            Image(systemName: systemImage ?? "arrow.down.circle.fill")
                .font(.largeTitle)
                .foregroundStyle(Color.accentColor)
            if let title {
                Text(title).font(.headline)
            }
        }
        .multilineTextAlignment(.center)
        .padding(Theme.Space.l)
        .floatingSurface(
            in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
        )
    }
}

// MARK: - Previews

/// Shows `content` on the page background once in light and once in dark, side by side.
private struct LightAndDark<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        HStack(spacing: 0) {
            panel(.light)
            panel(.dark)
        }
    }

    private func panel(_ scheme: ColorScheme) -> some View {
        content
            .padding(Theme.Space.xl)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Theme.Surface.page)
            .environment(\.colorScheme, scheme)
    }
}

/// Everything in the design system that is a plain view, for the light/dark and AX previews.
private struct ComponentGallery: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xl) {
            SectionHeader(
                "Dataset", subtitle: "43 classes · 39,209 images", systemImage: "photo.stack"
            ) {
                Button("Sort") {}.appSecondaryButton()
            }
            Card {
                ReadinessRow("2 or more classes included", state: .met, detail: "43 included")
                ReadinessRow("Add 50 or more images to measure accuracy", state: .info)
                ReadinessRow("Include at least 2 classes", state: .unmet)
                ReadinessRow("Some classes have few images", state: .warning)
            }
            TileGrid(minimum: 140) {
                StatTile("Loss", value: "0.131", numeric: 0.131, caption: "Down from 0.204",
                         systemImage: "arrow.down.right", tone: .success)
                StatTile("Validation", value: "91.2%", numeric: 91.2, caption: "Best 93.0%")
                StatTile("Epoch", value: "3 / 15")
                StatTile("Elapsed", value: "1:42", tone: .warning)
            }
            HStack(spacing: Theme.Space.l) {
                ProgressRing(value: 0.42, size: 64) { Text("42%").font(.caption.bold()) }
                ProgressRing(value: nil, size: 64)
                ProgressRing(value: 1, size: 28, tone: .success)
                MeterBar(value: 0.6).frame(width: 120)
                MeterBar(value: 0.25, tone: .warning).frame(width: 80)
            }
            HStack(spacing: Theme.Space.s) {
                StatusPill("Included", systemImage: "checkmark")
                StatusPill("Few images", tone: .warning)
                StatusPill("Ignored")
            }
            InlineNote("Training is running. Stop it to change the dataset.", tone: .warning)
            HStack {
                Button("Train") {}.appPrimaryButton()
                Button("Choose…") {}.appSecondaryButton()
                Button("Clear", role: .destructive) {}.appDestructiveButton()
                HoverIconButton(
                    systemImage: "xmark.circle.fill", hoverColor: .red,
                    label: "Ignore stop", help: "Ignore this class during training"
                ) {}
            }
            Text("Floating status")
                .padding(Theme.Space.m)
                .floatingSurface()
        }
    }
}

#Preview("Components – light and dark") {
    LightAndDark { ComponentGallery() }
        .frame(width: 1300, height: 900)
}

#Preview("Components – AX3") {
    Screen { ComponentGallery() }
        .frame(width: 480, height: 900)
        .dynamicTypeSize(.accessibility3)
}

#Preview("Screen and cards – light and dark") {
    LightAndDark {
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            SectionHeader("Training")
            Card {
                Text("Run").font(.headline)
                Text("Cards are opaque system surfaces with a hairline border.")
                    .foregroundStyle(.secondary)
            }
            Card(padding: Theme.Space.xl) {
                Text("Roomier card").font(.headline)
            }
        }
    }
    .frame(width: 900, height: 360)
}

#Preview("Chart card – light and dark") {
    LightAndDark {
        ChartCard("Loss", subtitle: "Lower is better", height: 120) {
            RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous)
                .fill(.quaternary)
                .overlay { Text("Chart goes here").foregroundStyle(.secondary) }
        }
    }
    .frame(width: 800, height: 320)
}

#Preview("Chart card – AX3") {
    Screen {
        ChartCard("Validation accuracy", subtitle: "Higher is better", height: 120) {
            RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous)
                .fill(.quaternary)
        }
    }
    .frame(width: 440, height: 560)
    .dynamicTypeSize(.accessibility3)
}

#Preview("Empty state – light and dark") {
    LightAndDark {
        EmptyState(
            "Add Training Images",
            systemImage: "folder.badge.plus",
            message: "Drop folders of labeled images here. Each folder becomes one class."
        ) {
            Button("Choose Folders…") {}.appPrimaryButton()
        }
    }
    .frame(width: 900, height: 420)
}

#Preview("Empty state – AX3") {
    Screen {
        EmptyState(
            "No Model Yet", systemImage: "brain",
            message: "Train a model to start classifying."
        ) {
            Button("Go to Training") {}.appPrimaryButton()
        }
    }
    .frame(width: 440, height: 640)
    .dynamicTypeSize(.accessibility3)
}

#Preview("Drop target – light and dark") {
    LightAndDark {
        VStack(spacing: Theme.Space.l) {
            Card { Text("Not targeted") }
            Card { Text("Targeted").frame(maxWidth: .infinity, minHeight: 120) }
                .dropTarget(
                    isTargeted: true, title: "Drop to add classes",
                    systemImage: "folder.badge.plus"
                )
            Card { Text("Targeted, no label").frame(maxWidth: .infinity, minHeight: 60) }
                .dropTarget(isTargeted: true)
        }
    }
    .frame(width: 900, height: 520)
}

#Preview("Drop target – AX3") {
    Screen {
        Card { Text("Targeted").frame(maxWidth: .infinity, minHeight: 160) }
            .dropTarget(isTargeted: true, title: "Drop to add classes")
    }
    .frame(width: 440, height: 420)
    .dynamicTypeSize(.accessibility3)
}
