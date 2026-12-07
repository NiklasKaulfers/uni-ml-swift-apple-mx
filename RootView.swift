import Accessibility
import SwiftUI
import UniformTypeIdentifiers

// MARK: - ShellActions

/// What the app shell offers to the screens inside it, and to the menu bar.
///
/// `RootView` owns everything that is not specific to one step: which step is showing, the two
/// file pickers, the "Clear Dataset?" confirmation and the status bar. A feature view reads this
/// value from the environment and asks the shell to do something instead of presenting
/// those things itself:
///
///     @Environment(\.shell) private var shell
///     Button("Choose Folders…") { shell.chooseFolders(adding: true) }
///
/// The same value is published as a focused scene value (`\.shell`), which is how
/// `AppCommands` reaches it from the menu bar; menu items cannot observe the model, so the five
/// plain values below are what they use to enable and disable themselves.
///
/// Every action guards itself (`train()` needs `canTrain`, a picker needs `!isBusy`, and so on),
/// because `AppModel` does not. Calling one that does not apply does nothing. Outside a
/// `RootView` (previews) the environment holds `ShellActions.inactive`, whose actions do nothing.
struct ShellActions {
    /// The step currently showing.
    let step: AppStep
    /// Whether a dataset is loaded.
    let hasDataset: Bool
    /// Whether training can start (`AppModel.canTrain`).
    let canTrain: Bool
    /// Whether an image can be classified (`AppModel.canClassify`).
    let canClassify: Bool
    /// Whether the model is importing or training (`AppModel.isBusy`).
    let isBusy: Bool

    private let openStep: (AppStep) -> Void
    private let chooseFoldersAction: (Bool) -> Void
    private let chooseImageAction: () -> Void
    private let confirmClearAction: () -> Void
    private let trainAction: () -> Void
    private let stopAction: () -> Void

    fileprivate init(
        step: AppStep, hasDataset: Bool, canTrain: Bool, canClassify: Bool, isBusy: Bool,
        open: @escaping (AppStep) -> Void,
        chooseFolders: @escaping (Bool) -> Void,
        chooseImage: @escaping () -> Void,
        confirmClearDataset: @escaping () -> Void,
        train: @escaping () -> Void,
        stop: @escaping () -> Void
    ) {
        self.step = step
        self.hasDataset = hasDataset
        self.canTrain = canTrain
        self.canClassify = canClassify
        self.isBusy = isBusy
        openStep = open
        chooseFoldersAction = chooseFolders
        chooseImageAction = chooseImage
        confirmClearAction = confirmClearDataset
        trainAction = train
        stopAction = stop
    }

    /// Shows `step`. Navigation is never forced: the shell only moves when asked.
    func open(_ step: AppStep) { openStep(step) }

    /// Opens the folder picker. With `adding` the chosen folders join the current dataset, each
    /// one a class (like a drop); otherwise they replace it. Afterwards the Dataset step shows.
    func chooseFolders(adding: Bool = false) { chooseFoldersAction(adding) }

    /// Opens the image picker; the chosen image is classified and the Classify step shows.
    func chooseImage() { chooseImageAction() }

    /// Asks "Clear Dataset?"; on confirmation the dataset is cleared (the trained model is kept).
    func confirmClearDataset() { confirmClearAction() }

    /// Starts training, if `canTrain`.
    func train() { trainAction() }

    /// Stops the running import or training, if any.
    func stop() { stopAction() }

    /// The value outside a `RootView`: reports nothing as possible and does nothing.
    static let inactive = ShellActions(
        step: .dataset, hasDataset: false, canTrain: false, canClassify: false, isBusy: false,
        open: { _ in }, chooseFolders: { _ in }, chooseImage: {}, confirmClearDataset: {},
        train: {}, stop: {}
    )
}

extension EnvironmentValues {
    /// The shell's actions. Feature views read this; `RootView` provides it.
    @Entry var shell = ShellActions.inactive
}

extension FocusedValues {
    /// The shell of the focused window, for menu commands. `nil` when no window is focused.
    @Entry var shell: ShellActions?
}

// MARK: - RootView

/// The app shell: navigation between the three steps, the status bar and everything the steps
/// share (file pickers, the clear confirmation, menu integration).
///
/// - macOS, iPad and visionOS: a `NavigationSplitView` with the steps in a sidebar.
/// - iPhone (compact width): a `TabView` with one `NavigationStack` per tab.
///
/// In both layouts the detail pane is a `NavigationStack` whose root is a feature view
/// (`DatasetView`, `TrainingView`, `ClassifyView`), wrapped by `StepPage`. The shell sets the
/// navigation title (and, on macOS, the subtitle) and the bottom status bar. Feature views must
/// not set `.navigationTitle`, but do attach their own `.toolbar` items. The shell adds no
/// scroll view or background: a feature view builds its own page (for instance with `Screen`).
struct RootView: View {
    @State private var model = AppModel()
    /// The showing step; restored with the scene.
    @SceneStorage("selectedStep") private var step: AppStep = .dataset

    @State private var isChoosingFolders = false
    /// Whether the folder picker that is open adds to the dataset (`true`) or replaces it.
    @State private var folderPickerAdds = false
    @State private var isChoosingImage = false
    @State private var isConfirmingClear = false
    /// Numbers for the confirmation message, captured when it is requested so they do not
    /// change to zero while the dialog fades out.
    @State private var clearCounts = (classes: 0, images: 0)
    /// Bumped when a clear is confirmed, to play the warning haptic.
    @State private var clearConfirmations = 0

    /// Short-lived notices stay put while VoiceOver is on: a timed message can vanish before it
    /// has been read, and its "Next" button with it.
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled

    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif

    var body: some View {
        let shell = self.shell
        layout
            #if os(macOS)
            .frame(minWidth: Theme.Size.windowMin.width, minHeight: Theme.Size.windowMin.height)
            #endif
            .environment(\.shell, shell)
            .focusedSceneValue(\.shell, shell)
            .fileImporter(
                isPresented: $isChoosingFolders, allowedContentTypes: [.folder],
                allowsMultipleSelection: true
            ) { result in
                guard case .success(let urls) = result, !urls.isEmpty, !model.isBusy else { return }
                model.importDataset(from: urls, adding: folderPickerAdds)
                step = .dataset
            }
            // A second `fileImporter` on the same view node would replace the first, so the
            // image picker lives on its own node.
            .background {
                Color.clear.fileImporter(
                    isPresented: $isChoosingImage, allowedContentTypes: [.image]
                ) { result in
                    guard case .success(let url) = result, model.canClassify else { return }
                    model.classify(imageAt: url)
                    step = .classify
                }
            }
            .confirmationDialog(
                "Clear Dataset?", isPresented: $isConfirmingClear, titleVisibility: .visible
            ) {
                Button("Clear Dataset", role: .destructive) {
                    guard !model.isBusy else { return }
                    clearConfirmations += 1
                    model.clearDataset()
                }
            } message: {
                Text(clearMessage)
            }
            // One timer and one announcement for the whole shell, not one per status bar
            // (the tab layout keeps a status bar in every visited tab).
            .task(id: model.notice?.id) { await dismissNoticeAutomatically() }
            .onChange(of: model.notice) { _, notice in
                if let notice {
                    AccessibilityNotification.Announcement(notice.message).post()
                }
            }
            .appFeedback(trigger: model.notice) { _, notice in
                switch notice?.kind {
                case .success: AppFeedback.success
                case .warning: AppFeedback.warning
                case .error: AppFeedback.error
                case .info, .progress, nil: nil
                }
            }
            .appFeedback(.warning, trigger: clearConfirmations)
    }

    // MARK: Shell actions

    /// The actions offered to the steps and the menu bar. Rebuilt with every body evaluation, so
    /// the plain values it carries stay current.
    private var shell: ShellActions {
        ShellActions(
            step: step, hasDataset: model.hasDataset, canTrain: model.canTrain,
            canClassify: model.canClassify, isBusy: model.isBusy,
            open: { step = $0 },
            chooseFolders: { adding in
                guard !model.isBusy else { return }
                folderPickerAdds = adding
                isChoosingFolders = true
            },
            chooseImage: {
                guard model.canClassify else { return }
                isChoosingImage = true
            },
            confirmClearDataset: {
                guard model.hasDataset, !model.isBusy else { return }
                clearCounts = (
                    model.activeClasses.count + model.inactiveClasses.count,
                    model.totalImageCount
                )
                isConfirmingClear = true
            },
            train: {
                guard model.canTrain else { return }
                model.train()
            },
            stop: { model.cancel() }
        )
    }

    private var clearMessage: String {
        let classes = Self.count(clearCounts.classes, "class", "classes")
        let images = Self.count(clearCounts.images, "image", "images")
        return "Removes \(classes) and \(images) from this session. The trained model is kept."
    }

    private static func count(_ number: Int, _ singular: String, _ plural: String) -> String {
        "\(number.formatted()) \(number == 1 ? singular : plural)"
    }

    /// Hides short-lived notices after a while: 5 s for info and success, 10 s when the notice
    /// offers a next step. Warnings and errors stay until dismissed or replaced. Restarted
    /// (through `.task(id:)`) for every new notice.
    private func dismissNoticeAutomatically() async {
        guard let notice = model.notice, !voiceOverEnabled else { return }
        let seconds: Double
        switch notice.kind {
        case .info, .success: seconds = notice.next == nil ? 5 : 10
        case .progress, .warning, .error: return
        }
        try? await Task.sleep(for: .seconds(seconds))
        guard !Task.isCancelled, model.notice?.id == notice.id else { return }
        model.dismissNotice()
    }

    // MARK: Layouts

    @ViewBuilder private var layout: some View {
        #if os(iOS)
        if horizontalSizeClass == .compact { tabs } else { splitView }
        #else
        splitView
        #endif
    }

    /// The sidebar selection. Ignores `nil`, so the sidebar can never end up with nothing
    /// selected (clicking empty space in a macOS sidebar tries to deselect).
    private var selection: Binding<AppStep?> {
        Binding(get: { step }, set: { if let new = $0 { step = new } })
    }

    private var splitView: some View {
        NavigationSplitView {
            List(selection: selection) {
                ForEach(AppStep.allCases) { item in
                    SidebarRow(
                        step: item, summary: model.summary(for: item), isSelected: item == step
                    )
                    .tag(item)
                }
            }
            .listStyle(.sidebar)
            .navigationTitle("Traffic Signs")
            .navigationSplitViewColumnWidth(
                min: Theme.Size.sidebarMin, ideal: Theme.Size.sidebarIdeal,
                max: Theme.Size.sidebarMax
            )
        } detail: {
            NavigationStack {
                StepPage(model: model, step: step)
            }
        }
    }

    #if os(iOS)
    private var tabs: some View {
        TabView(selection: $step) {
            ForEach(AppStep.allCases) { item in
                Tab(item.title, systemImage: item.symbol, value: item) {
                    NavigationStack {
                        StepPage(model: model, step: item)
                    }
                }
            }
        }
    }
    #endif
}

// MARK: - StepPage

/// One step's feature view with the shell's decoration: navigation title (and, on macOS, the
/// step's one-line summary as subtitle) and the status bar pinned to the bottom edge.
private struct StepPage: View {
    let model: AppModel
    let step: AppStep
    @Environment(\.shell) private var shell
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        feature
            .navigationTitle(step.title)
            #if os(macOS)
            .navigationSubtitle(model.summary(for: step).subtitle)
            #elseif os(iOS)
            .navigationBarTitleDisplayMode(.large)
            #endif
            .safeAreaInset(edge: .bottom, spacing: 0) { statusBar }
    }

    @ViewBuilder private var feature: some View {
        switch step {
        case .dataset: DatasetView(model: model)
        case .train: TrainingView(model: model)
        case .classify: ClassifyView(model: model)
        }
    }

    private var statusBar: some View {
        ZStack {
            if let notice = model.notice {
                StatusBar(notice: notice, step: step, open: shell.open, dismiss: model.dismissNotice)
                    .transition(Theme.Motion.appear(reduceMotion: reduceMotion))
            }
        }
        // Reduce Motion keeps a short fade (the transition above is opacity only).
        .animation(
            reduceMotion ? .easeInOut(duration: 0.2) : Theme.Motion.reveal,
            value: model.notice?.id
        )
    }
}

// MARK: - StatusBar

/// The one place the app talks to the user: a floating glass capsule with the current `Notice`.
///
/// Symbol and colour come from the notice's kind (never colour alone), followed by the message,
/// an optional "Next: <step>" button (hidden when that is the step already showing) and a
/// dismiss button. The shell, not this view, announces notices to VoiceOver and dismisses
/// short-lived ones; see `RootView`.
private struct StatusBar: View {
    let notice: Notice
    /// The step this bar is shown on.
    let step: AppStep
    let open: (AppStep) -> Void
    let dismiss: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let isLarge = dynamicTypeSize.isAccessibilitySize
        // At accessibility sizes the controls move below the message.
        let layout = isLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.Space.s))
            : AnyLayout(HStackLayout(spacing: Theme.Space.m))
        let shape = isLarge
            ? AnyShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            : AnyShape(Capsule())

        layout {
            message
            controls
        }
        .padding(.horizontal, Theme.Space.l)
        .padding(.vertical, Theme.Space.s)
        .floatingSurface(in: shape)
        .frame(maxWidth: 640)
        .padding(.horizontal, Theme.Space.l)
        .padding(.bottom, Theme.Space.s)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Dismiss", dismiss)
    }

    private var tone: Tone {
        switch notice.kind {
        case .success: .success
        case .warning: .warning
        case .error: .destructive
        case .info: .accent
        case .progress: .neutral
        }
    }

    private var message: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s) {
            symbol
            Text(notice.message)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private var symbol: some View {
        let image = Image(systemName: tone.symbol).foregroundStyle(tone.color)
        if let name = tone.accessibilityName {
            image.accessibilityLabel(name)
        } else {
            image.accessibilityHidden(true)
        }
    }

    private var controls: some View {
        HStack(spacing: Theme.Space.s) {
            if let next = notice.next, next != step {
                Button {
                    open(next)
                } label: {
                    Label("Next: \(next.title)", systemImage: "arrow.right")
                        .labelStyle(.titleAndIcon)
                        .font(.callout.weight(.semibold))
                        .frame(minHeight: Theme.Size.minTarget)
                        .contentShape(.rect)
                }
                .buttonStyle(.borderless)
                .accessibilityHint("Opens \(next.title)")
            }
            Button(action: dismiss) {
                Image(systemName: "xmark")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(minWidth: Theme.Size.minTarget, minHeight: Theme.Size.minTarget)
                    .contentShape(.rect)
            }
            .buttonStyle(.borderless)
            .help("Dismiss")
            .accessibilityLabel("Dismiss")
        }
        .fixedSize()
    }
}

// MARK: - SidebarRow

/// A step in the sidebar: symbol, title and the step's one-line summary, with a progress ring
/// while it runs and a green check once its result exists. A blocked step keeps a normal
/// title but a tertiary symbol; its subtitle says why. VoiceOver reads one element,
/// "Training, Epoch 4 of 15".
private struct SidebarRow: View {
    let step: AppStep
    let summary: StepSummary
    let isSelected: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        HStack(spacing: Theme.Space.s) {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(step.title)
                    Text(summary.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 1)
                }
            } icon: {
                icon
            }
            Spacer(minLength: 0)
            indicator
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(step.title), \(summary.subtitle)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder private var icon: some View {
        let image = Image(systemName: step.symbol)
        if case .blocked = summary.state {
            image.foregroundStyle(.tertiary)
        } else {
            image
        }
    }

    @ViewBuilder private var indicator: some View {
        switch summary.state {
        case .running(let fraction):
            ProgressRing(value: fraction, lineWidth: 2, size: 16, tone: .neutral)
        case .done:
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .imageScale(.small)
        case .idle, .blocked:
            EmptyView()
        }
    }
}

#Preview {
    RootView()
}
