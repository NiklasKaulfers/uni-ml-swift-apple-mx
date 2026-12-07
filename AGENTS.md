# AGENTS.md

A SwiftUI app that trains and runs a small traffic-sign image classifier on-device with
[MLX Swift](https://github.com/ml-explore/mlx-swift). The user picks a folder of labelled
images, trains a CNN, and classifies single images with the result.

## Layout

The repository root (the folder that holds `Untitled Project.xcodeproj`) is the app's source
folder; there is no `MyApp/` subfolder.

```
Untitled Project.xcodeproj  Xcode project; one target and scheme, both called "MyApp"
MyApp.swift                 @main App entry point: window, sizing, menu commands
RootView.swift              App shell: sidebar / tab bar, status bar, file pickers, ShellActions
AppCommands.swift           Menu bar commands and keyboard shortcuts
AppModel.swift              @Observable view model: state, async tasks, saving the model;
                            also the value types the views read (AppStep, Notice, StepSummary, …)
Features/
  DatasetView.swift         Step 1: bring in and curate the images
  TrainingView.swift        Step 2: configure, run and watch training
  ClassifyView.swift        Step 3: try the model on an image
Design/
  Theme.swift               Tokens: spacing, radii, sizes, motion, type roles, surfaces, Tone
  Components.swift          Shared views (Screen, Card, StatTile, …) and view modifiers
  Haptics.swift             appFeedback(…): iOS-only haptics, a no-op elsewhere
  ClassNameFormatter.swift  "speed_limit_50" → "Speed Limit 50" for display
ML/
  TrafficSignDataset.swift  Folder-per-class loader → LabeledImages (raw RGB bytes + labels)
  ImageLoader.swift         ImageIO decoding, BMP alpha fix, resize to size×size RGB (HWC)
  TrafficSignNet.swift      VGG-style CNN (MLXNN Module), NHWC input → logits
  TrafficSignClassifier.swift  Training loop, inference, .safetensors save/load
Assets.xcassets             (git-ignored)
```

The project's one source group is a **file-system synchronized group** whose path is `.`, the
repository root: every Swift file you add anywhere under it joins the target automatically,
with no `project.pbxproj` edit needed. Only `AGENTS.md` and `CLAUDE.md` are excluded from the
target, so any other non-Swift file placed in the tree gets copied into the app bundle. Keep
docs to those two files.

## Build

There is no SwiftPM `Package.swift`; build with Xcode or `xcodebuild` (MLX needs Xcode's
Metal toolchain, so `swift build` will not work).

```sh
xcodebuild -project "Untitled Project.xcodeproj" -scheme MyApp \
  -destination 'platform=macOS' build
```

- Targets macOS 15+, iOS 18+, visionOS. macOS on Apple silicon is the main dev target.
  MLX needs a real Metal GPU, so it does not work in the iOS Simulator; use a device.
- Dependency: `mlx-swift` (products `MLX`, `MLXNN`, `MLXOptimizers`), up-to-next-minor from
  0.33.0; the pin is in `project.xcworkspace/xcshareddata/swiftpm/Package.resolved`.
- No test target exists yet. Check changes by building, and by running the app when the
  change affects behaviour.

## Swift and concurrency conventions

Build settings that shape the code:

- `SWIFT_VERSION = 5.0` with `SWIFT_APPROACHABLE_CONCURRENCY = YES`.
- `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`: **every declaration is MainActor by default.**
- `SWIFT_UPCOMING_FEATURE_MEMBER_IMPORT_VISIBILITY = YES`: import each module whose members
  you use (e.g. `CoreGraphics`, `Foundation`) in that file.

Rules that follow:

- Everything under `ML/` is marked `nonisolated` (types and enums) so it can run off the main
  actor. Keep it that way for new ML or data code, and keep value types `Sendable`.
- Heavy work in `AppModel` runs through `@concurrent private nonisolated static func`s
  awaited from a stored `Task`. Do **not** switch to `Task.detached`: the current design keeps
  the work inside the calling task, so `cancel()` reaches the loops through
  `Task.isCancelled` / `Task.checkCancellation()`.
- Progress callbacks are `@Sendable` and hop back with `Task { @MainActor in … }`.
- `TrafficSignClassifier` is `@unchecked Sendable` but not thread-safe: use one instance from
  one task at a time.

## ML specifics

- Images are `AppModel.imageSize` (48) square; the size must be divisible by 8 (three 2×2
  max-pools in `TrafficSignNet`).
- Tensor layout is NHWC `[batch, H, W, 3]`. Pixels are stored as `UInt8` and normalized to
  roughly [-1, 1] with `x / 127.5 - 1` in `TrafficSignClassifier.normalize`. Training and
  inference must go through the same path.
- Call `eval(...)` after optimizer updates and after loading weights; MLX is lazy.
- Switch `model.train(true/false)` correctly around dropout (see `accuracy` and `predict`).
- A validation split (default 15%) is held out only when the dataset has ≥ 50 images;
  otherwise `validationAccuracy` is `nil`.
- Training a new model only replaces the old one when it finishes; a cancelled run keeps
  the previous model.

### Persistence

The trained model is saved as a single `.safetensors` file at
`URL.applicationSupportDirectory/TrafficSignModel.safetensors` (inside the sandbox container
on macOS). Class names (JSON) and `imageSize` go in the file's metadata. `AppModel.init`
loads it with `verify: [.all]` and silently ignores failures, so **changing the network
architecture or parameter names makes old saved models stop loading** without an error.
Mention this when you change `TrafficSignNet`.

## Dataset format

```
SomeFolder/
  stop/            img001.png, img002.jpg, …
  yield/           …
  speed_limit_50/  …
```

Each direct subfolder is one class (folder name = label, sorted with
`localizedStandardCompare`). Images may be nested deeper. Supported extensions are listed in
`TrafficSignDataset.imageExtensions`; other files (CSV annotations etc.) are ignored, and
undecodable images are counted in `skippedFiles`. GTSRB-style `.ppm` files work.

## Sandbox and file access

The app is sandboxed with `ENABLE_USER_SELECTED_FILES = readonly`. Files come from
`.fileImporter` (owned by `RootView`), and URLs must be wrapped in `startAccessingSecurityScopedResource()` /
`stopAccessingSecurityScopedResource()` while being read (see `AppModel.loadDataset` and
`classify(imageAt:)`). The app cannot write to user-chosen locations without changing
that entitlement.

## UI structure

- `RootView` is the shell. The three steps (`AppStep`: dataset, train, classify) show in a
  `NavigationSplitView` sidebar on macOS, iPad and visionOS and in a `TabView` on iPhone. It
  owns the `AppModel`, the navigation title and subtitle, the status bar, both
  `.fileImporter`s, the "Clear Dataset?" confirmation and the focused scene value that
  `AppCommands` reads. Menu shortcuts are declared only in `AppCommands.swift`.
- Feature views take `init(model:)` only and reach the shell through
  `@Environment(\.shell)` (`ShellActions`): `open(_:)`, `chooseFolders(adding:)`,
  `chooseImage()`, `confirmClearDataset()`, `train()`, `stop()`, plus the plain values `step`,
  `hasDataset`, `canTrain`, `canClassify`, `isBusy`. Do not add file importers or the clear
  confirmation to a feature view, and do not set `.navigationTitle` in one; do attach its own
  `.toolbar` items. A feature view keeps its own `.dropDestination`; the shell attaches none.
- Messages to the user go through `AppModel.post(...)`: it updates `status` and, except for
  `.progress` messages, posts a `Notice` that the shell's status bar shows (short-lived ones
  dismiss themselves; warnings and errors stay until dismissed). There are no per-screen
  banners; use `InlineNote` for a persistent in-screen explanation.
- `Design/` holds the visual vocabulary. Use its tokens (`Theme.Space`, `Theme.Radius`,
  `Theme.Motion`, `Tone`), its components and system text styles, semantic colours and SF
  Symbols instead of literals. Types added there are `nonisolated` and `Sendable`, like any
  plain value type.
- Liquid Glass (`glassEffect`, `GlassEffectContainer`, `.glass` / `.glassProminent` button
  styles) needs macOS 26 / iOS 26 and does not exist on visionOS. Always write it behind
  `#if !os(visionOS)` and `if #available(macOS 26, iOS 26, *)` with a `Material` fallback;
  `floatingSurface` and `appPrimaryButton()` already do this. Use glass for floating chrome
  only, never for content cards.
- Haptics (`appFeedback`) and `navigationSubtitle` are iOS-only and macOS-only respectively.
- Previews build their model with `AppModel.preview(...)` (DEBUG only; no disk access, no
  classifier). The default `AppModel()` reads the saved model from disk.

## Working with subagents

Subagents are useful, but each one spends the user's usage. Spawn them with intention:

- Use one only when it earns its keep: independent work that can run in parallel, or a large
  read-only search or review whose detail you do not need in your own context. For a few tool
  calls or a small edit, do the work directly.
- Match model and effort to the task. Use the cheapest model that can do the job (`haiku` for
  lookups, mechanical edits, reruns and small targeted fixes; `sonnet` for ordinary
  implementation) and a low effort by default. Keep stronger models and high effort for design
  decisions and genuinely hard debugging. The user has asked for this tuning, so pass an
  explicit lower effort on routine delegated work.
- A rerun must be narrower and cheaper than the first run. Do not repeat planning or review
  rounds without a concrete reason, and do not spawn agents for work that is already done.
- Keep fan-out small and scoped. Give each agent one clear task and exclusive ownership of its
  files, so two agents never edit the same file. Put a shared brief in a file and point agents
  at it instead of repeating it in every prompt, ask for short reports, and continue an
  existing agent with a follow-up rather than starting one that must rediscover the context.
- Builds are expensive too: run one `xcodebuild` at a time against a shared DerivedData
  path. Never stop processes by name; the user may have the app running.

## Style

- Swift API Design Guidelines, 4-space indent, roughly 100-column lines.
- Doc comments (`///`) on public types and on anything non-obvious (tensor shapes, units,
  why a workaround exists, as in `ImageLoader.ignoringUnusedAlpha`).
- User-facing text goes through `AppModel.post(...)` notices, shown by the shell's status bar
  (`status` still holds the latest text); errors are `LocalizedError` with a readable
  `errorDescription`.
- Keep the views thin: logic belongs in `AppModel` or `ML/`.
