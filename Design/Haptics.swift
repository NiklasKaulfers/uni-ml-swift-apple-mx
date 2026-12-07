import SwiftUI

/// The small, fixed vocabulary of haptic feedback the app uses. Haptics are rare and
/// meaningful: outcomes (`success`, `warning`, `error`), a discrete choice (`selection`), a
/// light tap (`impactLight`) and the start of a long-running task (`start`).
///
/// Feedback plays on iOS only. On macOS and visionOS the `appFeedback` modifiers do nothing
/// (`sensoryFeedback` is not available on visionOS 2, and Macs have no haptic engine to speak
/// of), so call sites never need `#if`.
nonisolated enum AppFeedback: Equatable, Sendable {
    case success, warning, error, selection, impactLight, start

    #if os(iOS)
    /// The system feedback this case maps to.
    var sensoryFeedback: SensoryFeedback {
        switch self {
        case .success: .success
        case .warning: .warning
        case .error: .error
        case .selection: .selection
        case .impactLight: .impact(weight: .light)
        // `SensoryFeedback.start` only plays on watchOS, so use a medium impact on iPhone.
        case .start: .impact(weight: .medium)
        }
    }
    #endif
}

extension View {
    /// Plays haptic feedback when `trigger` changes. `kind` receives the old and new value and
    /// returns the feedback to play, or `nil` for none.
    ///
    ///     .appFeedback(trigger: model.notice) { _, new in
    ///         switch new?.kind { case .success: .success; case .error: .error; default: nil }
    ///     }
    ///
    /// iOS only; a no-op on macOS and visionOS.
    func appFeedback<T: Equatable>(
        trigger: T, _ kind: @escaping (T, T) -> AppFeedback?
    ) -> some View {
        #if os(iOS)
        sensoryFeedback(trigger: trigger) { oldValue, newValue in
            kind(oldValue, newValue)?.sensoryFeedback
        }
        #else
        self
        #endif
    }

    /// Plays `kind` every time `trigger` changes.
    ///
    ///     .appFeedback(.selection, trigger: isIncluded)
    ///
    /// iOS only; a no-op on macOS and visionOS.
    func appFeedback(_ kind: AppFeedback, trigger: some Equatable) -> some View {
        #if os(iOS)
        sensoryFeedback(kind.sensoryFeedback, trigger: trigger)
        #else
        self
        #endif
    }
}

// MARK: - Preview

private struct HapticsPreview: View {
    @State private var count = 0
    @State private var isOn = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            Button("Success (count \(count))") { count += 1 }
                .appFeedback(.success, trigger: count)
            Toggle("Selection", isOn: $isOn)
                .appFeedback(trigger: isOn) { _, new in new ? .selection : .impactLight }
            Text("Haptics play on iOS devices only.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(Theme.Space.xl)
        .frame(maxWidth: 360)
    }
}

#Preview("Haptics") {
    HapticsPreview()
}

#Preview("Haptics – AX3") {
    HapticsPreview()
        .dynamicTypeSize(.accessibility3)
}
