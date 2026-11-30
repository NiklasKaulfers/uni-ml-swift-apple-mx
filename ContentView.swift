import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @State private var model = AppModel()
    @State private var pickingDataset = false
    @State private var pickingImage = false

    var body: some View {
        NavigationStack {
            Form {
                datasetSection
                trainingSection
                testSection
                Section { Text(model.status).foregroundStyle(.secondary) }
            }
            .formStyle(.grouped)
            .navigationTitle("Traffic Signs · MLX")
        }
        .fileImporter(isPresented: $pickingDataset, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result { model.importDataset(from: url) }
        }
        .fileImporter(isPresented: $pickingImage, allowedContentTypes: [.image]) { result in
            if case .success(let url) = result { model.classify(imageAt: url) }
        }
    }

    private var datasetSection: some View {
        Section("Dataset") {
            Button("Choose Dataset Folder…") { pickingDataset = true }
                .disabled(model.isBusy)
            if let progress = model.loadingProgress {
                ProgressView(value: progress)
            }
            if model.dataset != nil {
                LabeledContent(model.datasetName ?? "Folder", value: "\(model.activeImageCount) images")
                DisclosureGroup("\(model.activeClasses.count) classes") {
                    ForEach(model.activeClasses) { info in
                        classRow(info) {
                            Button {
                                model.ignoreClass(info.name)
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                            }
                            .buttonStyle(.borderless)
                            .foregroundStyle(.secondary)
                            .help("Ignore this class during training")
                            .accessibilityLabel("Ignore \(info.name)")
                        }
                    }
                }
                if !model.inactiveClasses.isEmpty {
                    DisclosureGroup("\(model.inactiveClasses.count) ignored") {
                        ForEach(model.inactiveClasses) { info in
                            classRow(info) {
                                Button("Add") { model.includeClass(info.name) }
                                    .buttonStyle(.borderless)
                                    .accessibilityLabel("Add \(info.name)")
                            }
                        }
                    }
                }
            }
        }
    }

    private func classRow(
        _ info: AppModel.ClassInfo, @ViewBuilder action: () -> some View
    ) -> some View {
        LabeledContent(info.name) {
            HStack {
                Text("\(info.imageCount)").monospacedDigit()
                action().disabled(model.isBusy)
            }
        }
    }

    private var trainingSection: some View {
        Section("Training") {
            Stepper("Epochs: \(model.config.epochs)", value: $model.config.epochs, in: 1...100)
                .disabled(model.isBusy)
            HStack {
                Button("Train") { model.train() }
                    .disabled(model.isBusy || model.dataset == nil)
                if model.isBusy {
                    Button("Stop", role: .cancel) { model.cancel() }
                }
            }
            if let last = model.history.last {
                ProgressView(value: Double(last.epoch), total: Double(last.epochs))
            }
            ForEach(model.history) { report in
                LabeledContent("Epoch \(report.epoch)") {
                    Text(summary(of: report)).monospacedDigit()
                }
            }
        }
    }

    private var testSection: some View {
        Section("Test") {
            Button("Classify an Image…") { pickingImage = true }
                .disabled(model.isBusy || model.classifier == nil)
            if let image = model.testImage {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .scaledToFit()
                    .frame(maxHeight: 160)
            }
            ForEach(model.predictions) { prediction in
                VStack(alignment: .leading) {
                    LabeledContent(prediction.label,
                                   value: prediction.confidence.formatted(.percent.precision(.fractionLength(1))))
                    ProgressView(value: prediction.confidence)
                }
            }
        }
    }

    private func summary(of report: EpochReport) -> String {
        var text = "loss " + report.trainLoss.formatted(.number.precision(.fractionLength(3)))
        if let accuracy = report.validationAccuracy {
            text += " · val " + accuracy.formatted(.percent.precision(.fractionLength(1)))
        }
        return text
    }
}

#Preview {
    ContentView()
}
