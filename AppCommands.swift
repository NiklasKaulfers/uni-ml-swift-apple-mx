import SwiftUI

/// The app's menu-bar commands and keyboard shortcuts.
///
/// All of them go through the focused window's `ShellActions`. A command's body cannot observe
/// the model, so each item enables itself from the plain values the shell publishes (`isBusy`,
/// `canTrain`, `canClassify`, `hasDataset`); with no focused window everything is disabled.
/// Feature views must not declare these shortcuts again.
///
/// | Menu  | Item                       | Shortcut |
/// |-------|----------------------------|----------|
/// | File  | Choose Dataset Folders…    | ⌘O       |
/// |       | Classify Image…            | ⇧⌘O      |
/// |       | Clear Dataset…             | ⇧⌘⌫      |
/// | View  | Dataset / Training / Classify | ⌘1 / ⌘2 / ⌘3 |
/// | Model | Train                      | ⌘R       |
/// |       | Stop                       | ⌘.       |
struct AppCommands: Commands {
    @FocusedValue(\.shell) private var shell

    var body: some Commands {
        // One window owns one model, so "New Window" (⌘N) goes; the file actions take its place.
        CommandGroup(replacing: .newItem) {
            Button("Choose Dataset Folders…") { shell?.chooseFolders() }
                .keyboardShortcut("o")
                .disabled(shell.map { $0.isBusy } ?? true)
            Button("Classify Image…") { shell?.chooseImage() }
                .keyboardShortcut("o", modifiers: [.command, .shift])
                .disabled(!(shell?.canClassify ?? false))
            Divider()
            Button("Clear Dataset…") { shell?.confirmClearDataset() }
                .keyboardShortcut(.delete, modifiers: [.command, .shift])
                .disabled(!canClear)
        }

        CommandGroup(before: .sidebar) {
            ForEach(AppStep.allCases) { step in
                Toggle(step.title, isOn: showing(step))
                    .keyboardShortcut(KeyEquivalent(step.shortcutKey), modifiers: .command)
                    .disabled(shell == nil)
            }
            Divider()
        }

        CommandMenu("Model") {
            Button("Train") { shell?.train() }
                .keyboardShortcut("r")
                .disabled(!(shell?.canTrain ?? false))
            Button("Stop") { shell?.stop() }
                .keyboardShortcut(".")
                .disabled(!(shell?.isBusy ?? false))
        }
    }

    private var canClear: Bool {
        guard let shell else { return false }
        return shell.hasDataset && !shell.isBusy
    }

    /// A checkmark next to the showing step; choosing a step shows it.
    private func showing(_ step: AppStep) -> Binding<Bool> {
        Binding(
            get: { shell?.step == step },
            set: { _ in shell?.open(step) }
        )
    }
}
