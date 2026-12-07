import Accessibility
import CoreGraphics
import Foundation
import SwiftUI

/// Step 1: bring in and curate the training images.
///
/// Every class (folder) is a thumbnail card that can be tapped to leave it out of, or put it
/// back into, training. Around the grid: a summary of the dataset, a readiness checklist with
/// the "Continue to Training" call to action, and the states of an import (empty, reading,
/// training-locked).
///
/// File picking and the "Clear Dataset?" confirmation belong to the shell (`ShellActions`);
/// this view keeps its own whole-pane folder drop destination. Import problems arrive as
/// shell notices, so nothing here shows an error.
struct DatasetView: View {
    let model: AppModel
    @Environment(\.shell) private var shell
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// Whether this pane (not the window) is at least `Theme.Size.wideLayoutMinWidth` wide.
    /// Only the verdict is stored, so resizing re-renders the page just when it flips.
    @State private var isPaneWide = DatasetView.initialIsPaneWide
    @State private var isDropTargeted = false
    @State private var sort = ClassSort.name
    @State private var searchText = ""
    /// Bumped for every card toggle; keys the iOS selection haptic.
    @State private var toggleCount = 0

    init(model: AppModel) {
        self.model = model
    }

    /// More classes than this show the filter field.
    private static let searchThreshold = 12

    /// A Mac pane is almost always wide; starting there avoids a flash of the stacked layout
    /// before the first measurement arrives.
    private static let initialIsPaneWide: Bool = {
        #if os(macOS)
        return true
        #else
        return false
        #endif
    }()

    var body: some View {
        // Everything derived from the model is computed once per evaluation, here.
        let data = DatasetSnapshot(model: model)
        let isWide = isPaneWide && !dynamicTypeSize.isAccessibilitySize
        let isSearchable = data.classCount > Self.searchThreshold
        let canContinue = data.isTrainable && !model.isLoadingDataset

        page(data, isWide: isWide, isSearchable: isSearchable, canContinue: canContinue)
            .onGeometryChange(for: Bool.self) { proxy in
                proxy.size.width >= Theme.Size.wideLayoutMinWidth
            } action: { isWide in
                isPaneWide = isWide
            }
            .overlay { dropHighlight }
            .dropDestination(for: URL.self) { urls, _ in
                addDroppedFolders(urls)
            } isTargeted: {
                isDropTargeted = $0
            }
            .toolbar { toolbarItems(data, isWide: isWide) }
            .modifier(ClassSearch(isEnabled: isSearchable, text: $searchText))
            .onChange(of: isSearchable) { _, searchable in
                // A filter must not linger, invisible, once the field goes away.
                if !searchable { searchText = "" }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if data.hasDataset && !isWide {
                    continueBar(canContinue: canContinue)
                }
            }
            .appFeedback(.selection, trigger: toggleCount)
    }

    // MARK: Pages

    @ViewBuilder
    private func page(
        _ data: DatasetSnapshot, isWide: Bool, isSearchable: Bool, canContinue: Bool
    ) -> some View {
        if data.hasDataset {
            loadedPage(
                data, isWide: isWide, isSearchable: isSearchable, canContinue: canContinue)
        } else if model.isLoadingDataset {
            firstImportPage
        } else {
            emptyPage
        }
    }

    /// No dataset yet: the invitation and a picture of the folder structure.
    private var emptyPage: some View {
        Screen {
            EmptyState(
                "Add Training Images",
                systemImage: "folder.badge.plus",
                message: """
                    Drop folders of labeled images here. Each folder becomes one class, \
                    named after the folder.
                    """
            ) {
                Button("Choose Folders…") { shell.chooseFolders() }
                    .appPrimaryButton()
                    .controlSize(.large)
                    .keyboardShortcut(.defaultAction)
            }
            .frame(maxWidth: .infinity)
            HowItWorksCard()
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
        }
    }

    /// The first import, before any class exists to show.
    private var firstImportPage: some View {
        Screen {
            ImportProgressCard(
                progress: model.loadingProgress, counts: model.loadingCounts,
                cancel: { model.cancel() }
            )
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
            .padding(.top, Theme.Space.xxl)
        }
    }

    private func loadedPage(
        _ data: DatasetSnapshot, isWide: Bool, isSearchable: Bool, canContinue: Bool
    ) -> some View {
        let query = isSearchable
            ? searchText.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        return Screen(maxWidth: Theme.Size.wideContentMaxWidth) {
            if model.isLoadingDataset {
                ImportProgressCard(
                    progress: model.loadingProgress, counts: model.loadingCounts,
                    cancel: { model.cancel() }
                )
                .transition(Theme.Motion.appear(reduceMotion: reduceMotion))
            }
            if model.isTraining {
                InlineNote("Training is running. Stop it to change the dataset.", tone: .warning)
                    .transition(Theme.Motion.appear(reduceMotion: reduceMotion))
            }
            overview(data, isWide: isWide, canContinue: canContinue)
            classSections(data, isWide: isWide, query: query)
            guidance
        }
        .motion(value: model.activity)
    }

    // MARK: Overview

    /// Dataset summary and readiness: two cards side by side when wide (with the call to action
    /// inside the readiness card), one stacked card otherwise (the call to action then floats
    /// at the bottom, see `continueBar`).
    @ViewBuilder
    private func overview(
        _ data: DatasetSnapshot, isWide: Bool, canContinue: Bool
    ) -> some View {
        if isWide {
            HStack(alignment: .top, spacing: Theme.Space.l) {
                DatasetSummaryBlock(data: data)
                    .padding(Theme.Space.l)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .cardSurface()
                VStack(alignment: .leading, spacing: Theme.Space.m) {
                    readinessRows(data)
                    continueButton(canContinue: canContinue)
                }
                .padding(Theme.Space.l)
                .frame(maxWidth: 380, maxHeight: .infinity, alignment: .topLeading)
                .cardSurface()
            }
            .fixedSize(horizontal: false, vertical: true)
        } else {
            VStack(alignment: .leading, spacing: Theme.Space.m) {
                DatasetSummaryBlock(data: data)
                Divider()
                readinessRows(data)
            }
            .padding(Theme.Space.l)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardSurface()
        }
    }

    /// Requirements as a checklist, never as error text: what is met, what is missing, and
    /// the neutral note about the accuracy check (which never blocks training).
    private func readinessRows(_ data: DatasetSnapshot) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            if data.isTrainable {
                ReadinessRow(
                    "Ready to train", state: .met,
                    detail: "\(Counts.classes(data.included.count)) included")
            } else {
                ReadinessRow(
                    "Include at least 2 classes", state: .unmet,
                    detail: data.included.isEmpty
                        ? "No classes included"
                        : "\(Counts.classes(data.included.count)) included")
            }
            if data.holdsOutValidation {
                ReadinessRow(
                    "Accuracy check enabled", state: .met,
                    detail: "\(data.validationPercent)% of the images are held out to "
                        + "measure accuracy")
            } else if !data.willHoldOutValidation {
                ReadinessRow(
                    "Add \(AppModel.minimumImagesForValidation) or more images to measure accuracy",
                    state: .info,
                    detail: "You have \(Counts.images(data.includedImages)) in training")
            }
            if data.hasFewImagesWarning {
                ReadinessRow(
                    "Some classes have few images", state: .warning,
                    detail: "Classes marked with a warning may be hard to recognize.")
            }
        }
    }

    private func continueButton(canContinue: Bool) -> some View {
        Button {
            shell.open(.train)
        } label: {
            HStack(spacing: Theme.Space.s) {
                Text("Continue to Training")
                Image(systemName: "arrow.right").accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity)
        }
        .appPrimaryButton()
        .controlSize(.large)
        .disabled(!canContinue)
        .accessibilityHint(canContinue ? "Opens Training" : blockedReason)
    }

    /// Why Continue is off; shown beside the floating button and read as its hint.
    private var blockedReason: String {
        model.isLoadingDataset
            ? "Images are still loading."
            : "Include at least 2 classes to continue."
    }

    /// The floating "Continue to Training" on narrow panes. Before Liquid Glass the bar gets a
    /// material backdrop so scrolling cards do not run into the button.
    private func continueBar(canContinue: Bool) -> some View {
        VStack(spacing: Theme.Space.xs) {
            if !canContinue {
                Text(blockedReason)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            continueButton(canContinue: canContinue)
                .frame(maxWidth: 520)
        }
        .padding(.horizontal, Theme.Size.pagePadding)
        .padding(.vertical, Theme.Space.s)
        .frame(maxWidth: .infinity)
        .modifier(PreGlassBarBackground())
    }

    // MARK: Classes

    @ViewBuilder
    private func classSections(
        _ data: DatasetSnapshot, isWide: Bool, query: String
    ) -> some View {
        let included = arranged(data.included, query: query)
        let ignored = arranged(data.ignored, query: query)
        let lockedGrid = model.isBusy

        if !query.isEmpty && included.isEmpty && ignored.isEmpty {
            ContentUnavailableView.search(text: query)
        } else {
            if !included.isEmpty || query.isEmpty {
                VStack(alignment: .leading, spacing: Theme.Space.m) {
                    GroupHeader("Training Classes", count: data.included.count) {
                        if !isWide { sortMenu }
                    }
                    if included.isEmpty {
                        InlineNote("Every class is ignored. Tap a class below to include it.")
                    } else {
                        classGrid(included, includedCount: data.included.count,
                                  isLocked: lockedGrid)
                    }
                }
            }
            if !ignored.isEmpty {
                VStack(alignment: .leading, spacing: Theme.Space.m) {
                    GroupHeader(
                        "Ignored", count: data.ignored.count, detail: "Not used for training")
                    classGrid(ignored, includedCount: data.included.count, isLocked: lockedGrid)
                }
            }
        }
    }

    private func classGrid(
        _ entries: [ClassEntry], includedCount: Int, isLocked: Bool
    ) -> some View {
        let isLarge = dynamicTypeSize.isAccessibilitySize
        let columns = [
            isLarge
                ? GridItem(.adaptive(minimum: 280), spacing: Theme.Space.m, alignment: .top)
                : GridItem(
                    .adaptive(minimum: 150, maximum: 220), spacing: Theme.Space.m,
                    alignment: .top),
        ]
        let thumbnails = model.classThumbnails
        let transition: AnyTransition = reduceMotion
            ? .opacity : .scale(scale: 0.9).combined(with: .opacity)
        let grid = LazyVGrid(columns: columns, alignment: .leading, spacing: Theme.Space.m) {
            ForEach(entries) { entry in
                ClassCard(
                    entry: entry, thumbnail: thumbnails[entry.name], isLocked: isLocked
                ) {
                    toggle(entry, includedCount: includedCount)
                }
                .transition(transition)
            }
        }
        #if os(macOS)
        return grid.focusSection()
        #else
        return grid
        #endif
    }

    /// Sorted and filtered for display. Search matches the shown name and the folder name.
    private func arranged(_ entries: [ClassEntry], query: String) -> [ClassEntry] {
        let matching = query.isEmpty
            ? entries
            : entries.filter {
                $0.title.localizedStandardContains(query)
                    || $0.name.localizedStandardContains(query)
            }
        return sort.arranged(matching)
    }

    private var sortMenu: some View {
        Menu {
            sortPicker
        } label: {
            Label("Sort: \(sort.title)", systemImage: "arrow.up.arrow.down")
                .font(.subheadline)
                .frame(minHeight: Theme.Size.minTarget)
                .contentShape(.rect)
        }
        .fixedSize()
        .help("Change how classes are ordered")
    }

    private var sortPicker: some View {
        Picker("Sort Classes", selection: $sort) {
            ForEach(ClassSort.allCases) { option in
                Text(option.title).tag(option)
            }
        }
        .pickerStyle(.inline)
        .labelsHidden()
    }

    /// Flips a class between "Training Classes" and "Ignored". The model owns the semantics;
    /// this adds the animation, the haptic and a spoken confirmation (the card the user was on
    /// disappears from its group).
    private func toggle(_ entry: ClassEntry, includedCount: Int) {
        guard !model.isBusy else { return }
        toggleCount += 1
        withAnimation(Theme.Motion.resolved(Theme.Motion.quick, reduceMotion: reduceMotion)) {
            if entry.isIncluded {
                model.ignoreClass(entry.name)
            } else {
                model.includeClass(entry.name)
            }
        }
        let remaining = includedCount + (entry.isIncluded ? -1 : 1)
        let change = entry.isIncluded ? "ignored" : "included"
        let spoken = "\(entry.title) \(change). \(Counts.classes(remaining)) in training."
        AccessibilityNotification.Announcement(spoken).post()
    }

    /// Always-visible explanation of how to add more classes (the old "folder naming" help).
    private var guidance: some View {
        Text("""
            Tap a class to leave it out of training. To add more classes, drop folders here or \
            choose Add Class Folders. Name each folder after what it contains; images inside \
            it, even in subfolders, belong to that class.
            """)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private func toolbarItems(_ data: DatasetSnapshot, isWide: Bool) -> some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                shell.chooseFolders(adding: true)
            } label: {
                Label("Add Class Folders…", systemImage: "plus")
            }
            .disabled(model.isBusy)
            .help("Add folders to the dataset; each one becomes a class")

            if data.hasDataset {
                moreMenu(data, isWide: isWide)
            }
        }
    }

    private func moreMenu(_ data: DatasetSnapshot, isWide: Bool) -> some View {
        Menu {
            if isWide {
                Menu("Sort Classes", systemImage: "arrow.up.arrow.down") {
                    sortPicker
                }
                Divider()
            }
            Button("Replace Dataset…", systemImage: "arrow.triangle.2.circlepath") {
                shell.chooseFolders()
            }
            .disabled(model.isBusy)
            if data.hasIgnored {
                Button("Include All Classes", systemImage: "plus.circle") {
                    includeAll()
                }
                .disabled(model.isBusy)
            }
            Divider()
            Button("Clear Dataset…", systemImage: "trash", role: .destructive) {
                shell.confirmClearDataset()
            }
            .disabled(model.isBusy)
        } label: {
            Label("More", systemImage: "ellipsis.circle")
        }
        .help("More actions")
    }

    private func includeAll() {
        guard !model.isBusy else { return }
        withAnimation(Theme.Motion.resolved(Theme.Motion.quick, reduceMotion: reduceMotion)) {
            for info in model.inactiveClasses { model.includeClass(info.name) }
        }
    }

    // MARK: Drop

    /// Highlights the pane while folders are dragged over it. Never while an import or a
    /// training run is busy, because the drop would be refused.
    private var dropHighlight: some View {
        Color.clear
            .padding(Theme.Space.s)
            .dropTarget(
                isTargeted: isDropTargeted && !model.isBusy,
                title: "Drop to add classes",
                systemImage: "folder.badge.plus"
            )
            .allowsHitTesting(false)
    }

    /// Each dropped folder becomes one class. Files and a busy model are refused.
    private func addDroppedFolders(_ urls: [URL]) -> Bool {
        let folders = urls.filter {
            (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        }
        guard !model.isBusy, !folders.isEmpty else { return false }
        model.importDataset(from: folders, adding: true)
        return true
    }
}

// MARK: - Display data

/// How a class is ordered in the grid.
private nonisolated enum ClassSort: String, CaseIterable, Identifiable, Sendable {
    case name, mostImages, fewestImages

    var id: String { rawValue }

    var title: String {
        switch self {
        case .name: String(localized: "Name")
        case .mostImages: String(localized: "Most Images")
        case .fewestImages: String(localized: "Fewest Images")
        }
    }

    func arranged(_ entries: [ClassEntry]) -> [ClassEntry] {
        switch self {
        case .name:
            entries.sorted(by: ClassEntry.isOrderedByName)
        case .mostImages:
            entries.sorted {
                $0.count != $1.count
                    ? $0.count > $1.count : ClassEntry.isOrderedByName($0, $1)
            }
        case .fewestImages:
            entries.sorted {
                $0.count != $1.count
                    ? $0.count < $1.count : ClassEntry.isOrderedByName($0, $1)
            }
        }
    }
}

/// Why a class is flagged as having too few images to learn from.
private nonisolated enum CountWarning: Equatable, Sendable {
    /// Fewer than `minimumImages`.
    case fewImages
    /// Far fewer images than the typical class.
    case fewComparedToOthers

    static let minimumImages = 10
    /// A class under this share of the median class size is flagged ...
    static let medianShare = 0.15
    /// ... but only when there are at least this many classes to compare with.
    static let minimumClassesToCompare = 5

    init?(count: Int, median: Double, includedCount: Int) {
        if count < Self.minimumImages {
            self = .fewImages
        } else if includedCount >= Self.minimumClassesToCompare,
                  Double(count) < Self.medianShare * median {
            self = .fewComparedToOthers
        } else {
            return nil
        }
    }
}

/// One class as the grid shows it. Built once per evaluation of `DatasetView.body`, so cards
/// do only cheap work.
private nonisolated struct ClassEntry: Identifiable, Equatable, Sendable {
    /// The folder name: the identity for ignoring and including.
    let name: String
    /// `ClassNameFormatter.display(name)`.
    let title: String
    let count: Int
    /// Share of the largest class (0…1), for the meter.
    let fraction: Double
    let isIncluded: Bool
    /// Only ever set for included classes.
    let warning: CountWarning?

    var id: String { name }

    /// Spoken and tooltip text for `warning`.
    var warningText: String? {
        switch warning {
        case .fewImages?: "Only \(Counts.images(count))"
        case .fewComparedToOthers?: "Far fewer images than most classes"
        case nil: nil
        }
    }

    static func isOrderedByName(_ lhs: ClassEntry, _ rhs: ClassEntry) -> Bool {
        lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
    }
}

/// Number-and-noun strings with the right plural.
private nonisolated enum Counts {
    static func images(_ number: Int) -> String {
        number == 1 ? "1 image" : "\(number.formatted()) images"
    }

    static func classes(_ number: Int) -> String {
        number == 1 ? "1 class" : "\(number.formatted()) classes"
    }
}

/// Everything `DatasetView` derives from the model, read once per body evaluation. The model's
/// `activeClasses` and `inactiveClasses` rebuild their arrays on every access, so views must
/// not call them repeatedly.
private struct DatasetSnapshot {
    let hasDataset: Bool
    let name: String
    /// Classes in training, in dataset order (the view sorts and filters them).
    let included: [ClassEntry]
    let ignored: [ClassEntry]
    let totalImages: Int
    let includedImages: Int
    /// `var` so previews can show the unreadable-files note.
    var skippedFiles: Int
    let willHoldOutValidation: Bool
    /// Share of the images the model holds out for the accuracy check, in whole percent.
    let validationPercent: Int

    init(model: AppModel) {
        hasDataset = model.hasDataset
        name = model.datasetName ?? String(localized: "Dataset")
        skippedFiles = model.dataset?.skippedFiles ?? 0
        validationPercent = Int((model.config.validationSplit * 100).rounded())

        let active = model.activeClasses
        let inactive = model.inactiveClasses
        let counts = active.map(\.imageCount).sorted()
        let median = counts.isEmpty ? 0 : Double(counts[counts.count / 2])
        let largest = max(counts.last ?? 0, inactive.map(\.imageCount).max() ?? 0)

        func entry(_ info: AppModel.ClassInfo, isIncluded: Bool) -> ClassEntry {
            ClassEntry(
                name: info.name,
                title: ClassNameFormatter.display(info.name),
                count: info.imageCount,
                fraction: largest > 0 ? Double(info.imageCount) / Double(largest) : 0,
                isIncluded: isIncluded,
                warning: isIncluded
                    ? CountWarning(
                        count: info.imageCount, median: median, includedCount: active.count)
                    : nil)
        }
        included = active.map { entry($0, isIncluded: true) }
        ignored = inactive.map { entry($0, isIncluded: false) }
        includedImages = counts.reduce(0, +)
        totalImages = includedImages + inactive.reduce(0) { $0 + $1.imageCount }
        willHoldOutValidation = includedImages >= AppModel.minimumImagesForValidation
    }

    var classCount: Int { included.count + ignored.count }
    var hasIgnored: Bool { !ignored.isEmpty }
    /// At least two classes are in training.
    var isTrainable: Bool { included.count >= 2 }
    var holdsOutValidation: Bool { willHoldOutValidation && validationPercent > 0 }
    var hasFewImagesWarning: Bool { included.contains { $0.warning != nil } }
}

// MARK: - Class card

/// A class as a card: thumbnail, name, image count and a meter against the largest class.
///
/// The whole card is one toggle. Included classes show a check badge; ignored ones are dimmed,
/// desaturated, outlined with dashes and carry a plus badge, so the state never relies on
/// colour or opacity alone. A warning symbol marks classes with few images.
private struct ClassCard: View {
    let entry: ClassEntry
    let thumbnail: CGImage?
    let isLocked: Bool
    let toggle: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var isHovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
        Button(action: toggle) {
            content
                // Dimmed but still legible (secondary text must keep its contrast); the dashed
                // outline, plus badge and the "Ignored" group carry the state as well.
                .opacity(entry.isIncluded ? 1 : 0.8)
                .padding(Theme.Space.m)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(fill, in: shape)
                .overlay { outline(shape) }
                .contentShape(shape)
                #if os(macOS)
                .contentShape(.focusEffect, shape)
                #else
                .contentShape(.contextMenuPreview, shape)
                #endif
        }
        .buttonStyle(.plain)
        .disabled(isLocked)
        .onHover { isHovering = $0 }
        .motion(Theme.Motion.hover, value: isHovering)
        .contextMenu { contextMenu }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(entry.title), \(Counts.images(entry.count))")
        .accessibilityValue(spokenValue)
        .accessibilityHint(
            entry.isIncluded ? "Ignores this class in training" : "Includes this class in training"
        )
        .accessibilityAddTraits(.isToggle)
    }

    private var isLarge: Bool { dynamicTypeSize.isAccessibilitySize }

    private var fill: AnyShapeStyle {
        isHovering && !isLocked ? AnyShapeStyle(.quaternary) : Theme.Surface.card
    }

    @ViewBuilder
    private func outline(_ shape: RoundedRectangle) -> some View {
        if entry.isIncluded {
            shape.strokeBorder(.separator, lineWidth: Theme.Size.hairline)
        } else {
            shape.strokeBorder(.secondary, style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
        }
    }

    @ViewBuilder
    private var content: some View {
        if isLarge {
            HStack(alignment: .top, spacing: Theme.Space.m) {
                ClassThumbnail(image: thumbnail, isIncluded: entry.isIncluded)
                details
                badge
            }
        } else {
            VStack(alignment: .leading, spacing: Theme.Space.s) {
                HStack(alignment: .top) {
                    ClassThumbnail(image: thumbnail, isIncluded: entry.isIncluded)
                    Spacer(minLength: Theme.Space.s)
                    badge
                }
                details
            }
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            Text(entry.title)
                .font(.headline)
                .multilineTextAlignment(.leading)
                .lineLimit(isLarge ? 6 : 2, reservesSpace: !isLarge)
            HStack(spacing: Theme.Space.xs) {
                Text(Counts.images(entry.count))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText(value: Double(entry.count)))
                    .motion(value: entry.count)
                if let text = entry.warningText {
                    Image(systemName: "exclamationmark.circle.fill")
                        .foregroundStyle(.orange)
                        .help(text)
                }
            }
            MeterBar(
                value: entry.fraction, tone: entry.warning == nil ? .accent : .warning,
                height: 6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var badge: some View {
        Group {
            if entry.isIncluded {
                Image(systemName: "checkmark.circle.fill")
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, Color.accentColor)
            } else {
                Image(systemName: "plus.circle")
                    .foregroundStyle(.secondary)
            }
        }
        .font(.title3)
    }

    @ViewBuilder
    private var contextMenu: some View {
        if entry.isIncluded {
            Button("Ignore in Training", systemImage: "minus.circle", action: toggle)
                .disabled(isLocked)
        } else {
            Button("Include in Training", systemImage: "plus.circle", action: toggle)
                .disabled(isLocked)
        }
    }

    private var spokenValue: String {
        var value = entry.isIncluded ? String(localized: "Included") : String(localized: "Ignored")
        if let warning = entry.warningText { value += ", " + warning }
        return value
    }
}

/// The class picture (the first image of the class, 48 px) in a rounded tile, or a placeholder
/// symbol when there is none. Decorative: the card's text names the class.
private struct ClassThumbnail: View {
    let image: CGImage?
    let isIncluded: Bool

    var body: some View {
        ZStack {
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .interpolation(.medium)
                    .scaledToFill()
            } else {
                Image(systemName: "photo")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 56, height: 56)
        .background(.quaternary)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous))
        .saturation(isIncluded ? 1 : 0)
        .accessibilityHidden(true)
    }
}

// MARK: - Summary

/// The dataset's name, three headline figures (images, classes, images in training) and the
/// unreadable-files note with its explanation popover.
private struct DatasetSummaryBlock: View {
    let data: DatasetSnapshot
    @State private var showsSkippedInfo = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            Text(data.name)
                .font(.title2.bold())
                .lineLimit(2)
            figures
            if data.skippedFiles > 0 {
                skippedFilesButton
            }
        }
    }

    private var figures: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.Space.s))
            : AnyLayout(HStackLayout(alignment: .top, spacing: Theme.Space.xl))
        return layout {
            SummaryFigure(value: data.totalImages, singular: "image", plural: "images")
            SummaryFigure(value: data.classCount, singular: "class", plural: "classes")
            if data.hasIgnored {
                SummaryFigure(
                    value: data.includedImages, singular: "image in training",
                    plural: "images in training")
            }
        }
    }

    private var skippedTitle: String {
        data.skippedFiles == 1
            ? String(localized: "1 file couldn’t be read")
            : String(localized: "\(data.skippedFiles.formatted()) files couldn’t be read")
    }

    private var skippedFilesButton: some View {
        Button {
            showsSkippedInfo = true
        } label: {
            HStack(spacing: Theme.Space.xs) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .accessibilityHidden(true)
                Text(skippedTitle)
                Image(systemName: "info.circle")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .font(.subheadline)
            .frame(minHeight: Theme.Size.minTarget, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(skippedTitle)
        .accessibilityHint("Shows what this means")
        .popover(isPresented: $showsSkippedInfo) {
            Text("Files with an image extension that couldn’t be decoded were skipped.")
                .padding()
                .frame(width: 280)
                .presentationCompactAdaptation(.popover)
        }
    }
}

/// A big number over a caption ("5,798 / images"), read as one element.
private struct SummaryFigure: View {
    let value: Int
    let singular: String
    let plural: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value, format: .number)
                .font(Theme.Typography.statValue)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .contentTransition(.numericText(value: Double(value)))
                .motion(value: value)
            Text(value == 1 ? singular : plural)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Import and empty states

/// "Reading images…" with determinate progress, the running count and a Cancel button. Shown
/// alone for the first import and above the loaded layout when adding.
private struct ImportProgressCard: View {
    let progress: Double?
    let counts: (done: Int, total: Int)?
    let cancel: () -> Void

    @State private var isCancelling = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.Space.m))
            : AnyLayout(HStackLayout(alignment: .center, spacing: Theme.Space.l))
        Card {
            layout {
                bar
                Button(isCancelling ? "Cancelling…" : "Cancel") {
                    isCancelling = true
                    cancel()
                }
                .appSecondaryButton()
                .disabled(isCancelling)
            }
        }
    }

    /// Indeterminate until the first progress report (small folders never send one).
    private var bar: some View {
        ProgressView(value: progress.flatMap { $0 > 0 ? $0 : nil }) {
            Text("Reading images…")
        } currentValueLabel: {
            if let counts {
                Text("\(counts.done.formatted()) of \(counts.total.formatted()) images")
            }
        }
    }
}

/// The empty state's explanation of the folder structure, as a picture rather than a popover.
private struct HowItWorksCard: View {
    var body: some View {
        Card {
            Text("How it works")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            FolderTreeDiagram()
            Text("""
                Name each folder after what it contains. Images inside it, even in subfolders, \
                belong to that class. Drop folders one at a time or several together.
                """)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }
}

/// `TrafficSigns/` holding `stop/`, `yield/` and `speed_limit_50/`, each marked as a class.
private struct FolderTreeDiagram: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            row("TrafficSigns/", symbol: "folder.fill", level: 0)
            row("stop/", symbol: "folder.fill", level: 1, isClass: true)
            row("2 images", symbol: "photo.stack", level: 2, isDetail: true)
            row("yield/", symbol: "folder.fill", level: 1, isClass: true)
            row("speed_limit_50/", symbol: "folder.fill", level: 1, isClass: true)
        }
        .padding(Theme.Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .insetSurface()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            """
            Example: a folder named TrafficSigns holds three folders, stop, yield and \
            speed_limit_50. Each folder becomes one class.
            """
        )
    }

    private func row(
        _ name: String, symbol: String, level: Int, isClass: Bool = false, isDetail: Bool = false
    ) -> some View {
        HStack(spacing: Theme.Space.s) {
            Image(systemName: symbol)
                .foregroundStyle(isDetail ? Color.secondary : Color.accentColor)
            Text(name)
                .font(isDetail ? Font.callout : Font.callout.monospaced())
                .foregroundStyle(isDetail ? Color.secondary : Color.primary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: Theme.Space.s)
            if isClass && !dynamicTypeSize.isAccessibilitySize {
                StatusPill("Class")
            }
        }
        .padding(.leading, CGFloat(level) * Theme.Space.xl)
    }
}

// MARK: - Small helpers

/// A section heading with a count ("Training Classes 43"), an optional explanation and an
/// optional trailing control. One VoiceOver heading; the control stays separately reachable.
private struct GroupHeader<Accessory: View>: View {
    private let title: LocalizedStringKey
    private let count: Int
    private let detail: LocalizedStringKey?
    private let accessory: Accessory
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(
        _ title: LocalizedStringKey, count: Int, detail: LocalizedStringKey? = nil,
        @ViewBuilder accessory: () -> Accessory
    ) {
        self.title = title
        self.count = count
        self.detail = detail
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
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Space.xs) {
                Text(title)
                Text(count, format: .number).foregroundStyle(.secondary)
            }
            .font(Theme.Typography.sectionHeader)
            if let detail {
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

extension GroupHeader where Accessory == EmptyView {
    fileprivate init(_ title: LocalizedStringKey, count: Int, detail: LocalizedStringKey? = nil) {
        self.init(title, count: count, detail: detail) { EmptyView() }
    }
}

/// Adds the class filter field, but only when `isEnabled`: a handful of classes do not need
/// one. (The view's identity changes when the setting flips, which only happens on import.)
private struct ClassSearch: ViewModifier {
    let isEnabled: Bool
    @Binding var text: String

    @ViewBuilder
    func body(content: Content) -> some View {
        if isEnabled {
            content.searchable(text: $text, prompt: "Filter classes")
        } else {
            content
        }
    }
}

/// A bar material behind the floating Continue button, until Liquid Glass makes it unnecessary.
private struct PreGlassBarBackground: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(macOS 26, iOS 26, visionOS 26, *) {
            content
        } else {
            content.background(.bar)
        }
    }
}

// MARK: - Previews

#if DEBUG
private struct DatasetPreview: View {
    let model: AppModel

    var body: some View {
        NavigationStack {
            DatasetView(model: model)
                .navigationTitle("Dataset")
        }
    }
}

private func previewClasses(_ count: Int) -> [String] {
    (1...count).map { "sign_\($0)" }
}

#Preview("Empty – wide") {
    DatasetPreview(model: .preview(classNames: []))
        .frame(width: 1000, height: 760)
}

#Preview("Empty – compact, dark") {
    DatasetPreview(model: .preview(classNames: []))
        .frame(width: 400, height: 800)
        .preferredColorScheme(.dark)
}

#Preview("Empty – AX3") {
    DatasetPreview(model: .preview(classNames: []))
        .frame(width: 440, height: 900)
        .dynamicTypeSize(.accessibility3)
}

#Preview("Reading first import") {
    DatasetPreview(
        model: .preview(classNames: [], activity: .loadingDataset, loadingProgress: 0.42)
    )
    .frame(width: 900, height: 500)
}

#Preview("Loaded – wide") {
    DatasetPreview(model: .preview(imagesPerClass: 120, ignoring: ["no_entry"]))
        .frame(width: 1000, height: 760)
}

#Preview("Loaded – wide, dark") {
    DatasetPreview(model: .preview(imagesPerClass: 120, ignoring: ["no_entry", "yield"]))
        .frame(width: 1000, height: 760)
        .preferredColorScheme(.dark)
}

#Preview("Loaded – compact") {
    DatasetPreview(model: .preview(imagesPerClass: 120, ignoring: ["no_entry"]))
        .frame(width: 400, height: 800)
}

#Preview("Loaded – compact, dark") {
    DatasetPreview(model: .preview(imagesPerClass: 120, ignoring: ["no_entry"]))
        .frame(width: 400, height: 800)
        .preferredColorScheme(.dark)
}

#Preview("Loaded – AX3") {
    DatasetPreview(model: .preview(imagesPerClass: 120, ignoring: ["no_entry"]))
        .frame(width: 440, height: 900)
        .dynamicTypeSize(.accessibility3)
}

#Preview("Not ready – one class in training") {
    DatasetPreview(
        model: .preview(
            classNames: ["stop", "yield", "no_entry"], imagesPerClass: 30,
            ignoring: ["yield", "no_entry"])
    )
    .frame(width: 1000, height: 600)
}

#Preview("Few images – warnings") {
    DatasetPreview(model: .preview(imagesPerClass: 6))
        .frame(width: 1000, height: 600)
}

#Preview("Adding folders (reading)") {
    DatasetPreview(model: .preview(activity: .loadingDataset, loadingProgress: 0.6))
        .frame(width: 1000, height: 760)
}

#Preview("Training is running") {
    DatasetPreview(model: .preview(activity: .training))
        .frame(width: 1000, height: 760)
}

#Preview("Many classes – filter") {
    DatasetPreview(
        model: .preview(
            classNames: previewClasses(30), imagesPerClass: 80,
            ignoring: ["sign_3", "sign_17"])
    )
    .frame(width: 1000, height: 760)
}

#Preview("Class cards – light and dark") {
    let model = AppModel.preview(classNames: ["stop", "yield", "no_entry", "roundabout"])
    let entries = [
        ClassEntry(
            name: "stop", title: "Stop", count: 1200, fraction: 1, isIncluded: true,
            warning: nil),
        ClassEntry(
            name: "yield", title: "Yield", count: 8, fraction: 0.01, isIncluded: true,
            warning: .fewImages),
        ClassEntry(
            name: "no_entry", title: "No Entry", count: 90, fraction: 0.08, isIncluded: true,
            warning: .fewComparedToOthers),
        ClassEntry(
            name: "roundabout", title: "Roundabout", count: 640, fraction: 0.5,
            isIncluded: false, warning: nil),
    ]
    HStack(spacing: 0) {
        ForEach([ColorScheme.light, .dark], id: \.self) { scheme in
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 150, maximum: 220), alignment: .top)],
                spacing: Theme.Space.m
            ) {
                ForEach(entries) { entry in
                    ClassCard(
                        entry: entry, thumbnail: model.classThumbnails[entry.name],
                        isLocked: false, toggle: {})
                }
                ClassCard(
                    entry: entries[0], thumbnail: nil, isLocked: true, toggle: {})
            }
            .padding(Theme.Space.xl)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Theme.Surface.page)
            .environment(\.colorScheme, scheme)
        }
    }
    .frame(width: 900, height: 520)
}

#Preview("Summary with unreadable files") {
    var data = DatasetSnapshot(model: .preview(ignoring: ["no_entry"]))
    data.skippedFiles = 3
    return DatasetSummaryBlock(data: data)
        .padding(Theme.Space.xl)
        .frame(width: 420, height: 200, alignment: .topLeading)
}
#endif
