import SwiftUI

public struct ExportSheetView: View {
    @EnvironmentObject private var appState: AppState
    @ObservedObject private var exportManager = ExportManager.shared
    @Environment(\.dismiss) private var dismiss

    @State private var savedToPhotos: Bool = false
    @State private var saveErrorMessage: String?

    public init() {}

    public var body: some View {
        NavigationStack {
            ZStack {
                AuracutTheme.background.ignoresSafeArea()

                if let project = appState.activeProject {
                    ScrollView {
                        VStack(spacing: 18) {
                            settingsCard(project: project)
                            statusSection(project: project)
                        }
                        .padding(18)
                    }
                }
            }
            .navigationTitle("Export Video")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") {
                        exportManager.cancelExport()
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .onDisappear {
            if case .completed = exportManager.state {
                exportManager.reset()
            }
        }
    }

    private func settingsCard(project: Project) -> some View {
        let settings = appState.quickExportSettings
        let estBytes = settings.estimatedFileSizeBytes(durationSeconds: project.duration)
        let estText = ByteCountFormatter.string(fromByteCount: estBytes, countStyle: .file)
        let mbps = settings.bitrate.bitsPerSecond(for: settings.resolution) / 1_000_000

        return VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Resolution")
                    .font(.caption.bold())
                    .foregroundStyle(AuracutTheme.textSecondary)
                Picker("Resolution", selection: $appState.quickExportSettings.resolution) {
                    ForEach(ExportResolution.allCases) { res in
                        Text(res.rawValue).tag(res)
                    }
                }
                .pickerStyle(.segmented)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Frame Rate")
                    .font(.caption.bold())
                    .foregroundStyle(AuracutTheme.textSecondary)
                Picker("Frame Rate", selection: $appState.quickExportSettings.frameRate) {
                    ForEach(ExportFrameRate.allCases) { fps in
                        Text(fps.label).tag(fps)
                    }
                }
                .pickerStyle(.segmented)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Bitrate (\(mbps) Mbps)")
                    .font(.caption.bold())
                    .foregroundStyle(AuracutTheme.textSecondary)
                Picker("Bitrate", selection: $appState.quickExportSettings.bitrate) {
                    ForEach(ExportBitrateQuality.allCases) { q in
                        Text(q.rawValue).tag(q)
                    }
                }
                .pickerStyle(.segmented)
            }

            Toggle("HEVC (H.265) Hardware Codec", isOn: $appState.quickExportSettings.useHEVC)
                .tint(AuracutTheme.accentCyan)

            HStack {
                Text("Estimated File Size")
                    .font(.caption)
                    .foregroundStyle(AuracutTheme.textSecondary)
                Spacer()
                Text(estText)
                    .font(.subheadline.bold().monospaced())
                    .foregroundStyle(AuracutTheme.accentCyan)
            }
        }
        .padding(16)
        .background(AuracutTheme.surface, in: RoundedRectangle(cornerRadius: 16))
    }

    @ViewBuilder
    private func statusSection(project: Project) -> some View {
        switch exportManager.state {
        case .idle:
            let settings = appState.quickExportSettings
            Button {
                savedToPhotos = false
                saveErrorMessage = nil
                exportManager.startExport(project: project, settings: settings)
            } label: {
                Label("Export \(settings.resolution.rawValue) • \(settings.frameRate.rawValue)fps", systemImage: "square.and.arrow.up.fill")
                    .font(.headline)
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 15)
                    .background(AuracutTheme.accentCyan, in: RoundedRectangle(cornerRadius: 14))
            }

        case .exporting(let progress):
            VStack(spacing: 12) {
                ProgressView(value: progress)
                    .tint(AuracutTheme.accentCyan)
                HStack {
                    Text("Rendering with Metal...")
                        .font(.caption)
                        .foregroundStyle(AuracutTheme.textSecondary)
                    Spacer()
                    Text("\(Int((progress * 100).rounded()))%")
                        .font(.subheadline.bold().monospaced())
                        .foregroundStyle(AuracutTheme.accentCyan)
                }
                Button("Cancel Export", role: .destructive) {
                    exportManager.cancelExport()
                }
                .font(.caption.bold())
                .foregroundStyle(AuracutTheme.accentCoral)
            }
            .padding(16)
            .background(AuracutTheme.surface, in: RoundedRectangle(cornerRadius: 14))

        case .completed(let fileURL):
            VStack(spacing: 12) {
                Label("Export Complete", systemImage: "checkmark.circle.fill")
                    .font(.headline)
                    .foregroundStyle(AuracutTheme.accentCyan)

                Button {
                    Task {
                        do {
                            try await exportManager.saveToPhotosLibrary(fileURL: fileURL)
                            savedToPhotos = true
                        } catch {
                            saveErrorMessage = error.localizedDescription
                        }
                    }
                } label: {
                    Label(savedToPhotos ? "Saved to Photos" : "Save to Photos Library", systemImage: savedToPhotos ? "checkmark" : "photo.on.rectangle.angled")
                        .font(.subheadline.bold())
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(AuracutTheme.accentCyan, in: RoundedRectangle(cornerRadius: 12))
                }
                .disabled(savedToPhotos)

                ShareLink(item: fileURL) {
                    Label("Share Video...", systemImage: "square.and.arrow.up")
                        .font(.subheadline.bold())
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(AuracutTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 12))
                }

                if let saveErrorMessage {
                    Text(saveErrorMessage)
                        .font(.caption)
                        .foregroundStyle(AuracutTheme.accentCoral)
                }
            }
            .padding(16)
            .background(AuracutTheme.surface, in: RoundedRectangle(cornerRadius: 14))

        case .failed(let reason):
            VStack(spacing: 10) {
                Label("Export Failed", systemImage: "exclamationmark.triangle.fill")
                    .font(.headline)
                    .foregroundStyle(AuracutTheme.accentCoral)
                Text(reason)
                    .font(.caption)
                    .foregroundStyle(AuracutTheme.textSecondary)
                    .multilineTextAlignment(.center)
                Button("Try Again") {
                    exportManager.startExport(project: project, settings: appState.quickExportSettings)
                }
                .font(.subheadline.bold())
                .foregroundStyle(.black)
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
                .background(AuracutTheme.accentCyan, in: Capsule())
            }
            .padding(16)
            .background(AuracutTheme.surface, in: RoundedRectangle(cornerRadius: 14))
        }
    }
}
