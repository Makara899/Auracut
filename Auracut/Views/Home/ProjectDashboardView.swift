import SwiftUI

public struct ProjectDashboardView: View {
    @EnvironmentObject private var appState: AppState
    @State private var isGridView: Bool = true
    @State private var showingNewProjectSheet: Bool = false
    @State private var newProjectName: String = ""
    @State private var newAspectRatio: AspectRatioPreset = .portrait9x16
    @State private var renamingProjectID: UUID?
    @State private var renameDraft: String = ""

    private let gridColumns = [
        GridItem(.flexible(), spacing: 14),
        GridItem(.flexible(), spacing: 14)
    ]

    public init() {}

    public var body: some View {
        NavigationStack {
            ZStack {
                AuracutTheme.background.ignoresSafeArea()

                VStack(spacing: 16) {
                    headerBar
                    newProjectBanner
                    templatesStrip
                    projectsHeader

                    if appState.projectSummaries.isEmpty {
                        emptyStateView
                    } else if isGridView {
                        ScrollView {
                            LazyVGrid(columns: gridColumns, spacing: 14) {
                                ForEach(appState.projectSummaries) { summary in
                                    ProjectGridCard(
                                        summary: summary,
                                        onOpen: { Task { await appState.openProject(id: summary.id) } },
                                        onRename: {
                                            renamingProjectID = summary.id
                                            renameDraft = summary.name
                                        },
                                        onDuplicate: { Task { await appState.duplicateProject(id: summary.id) } },
                                        onDelete: { Task { await appState.deleteProject(id: summary.id) } }
                                    )
                                }
                            }
                            .padding(.horizontal, 16)
                            .padding(.bottom, 32)
                        }
                    } else {
                        List {
                            ForEach(appState.projectSummaries) { summary in
                                ProjectListRow(summary: summary)
                                    .listRowBackground(AuracutTheme.surface)
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        Task { await appState.openProject(id: summary.id) }
                                    }
                                    .swipeActions(edge: .trailing) {
                                        Button(role: .destructive) {
                                            Task { await appState.deleteProject(id: summary.id) }
                                        } label: {
                                            Label("Delete", systemImage: "trash")
                                        }
                                    }
                            }
                        }
                        .listStyle(.plain)
                        .scrollContentBackground(.hidden)
                    }
                }
            }
            .sheet(isPresented: $showingNewProjectSheet) {
                newProjectSheet
            }
            .alert("Rename Project", isPresented: Binding(
                get: { renamingProjectID != nil },
                set: { if !$0 { renamingProjectID = nil } }
            )) {
                TextField("Project name", text: $renameDraft)
                Button("Cancel", role: .cancel) { renamingProjectID = nil }
                Button("Save") {
                    if let id = renamingProjectID {
                        let name = renameDraft
                        renamingProjectID = nil
                        Task { await appState.renameProject(id: id, newName: name) }
                    }
                }
            }
        }
    }

    private var templatesStrip: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("1-Tap Templates")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(AuracutTheme.textSecondary)
                .padding(.horizontal, 16)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(ProjectTemplate.allCases) { tpl in
                        Button {
                            Task { await appState.createProjectFromTemplate(tpl) }
                            HapticManager.shared.clipAction()
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: tpl.systemImage)
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(AuracutTheme.accentCyan)
                                    .frame(width: 28, height: 28)
                                    .background(AuracutTheme.accentCyan.opacity(0.16), in: RoundedRectangle(cornerRadius: 8))
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(tpl.rawValue)
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundStyle(AuracutTheme.textPrimary)
                                    Text(tpl.subtitle)
                                        .font(.system(size: 10))
                                        .foregroundStyle(AuracutTheme.textSecondary)
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(AuracutTheme.surface, in: RoundedRectangle(cornerRadius: 12))
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(AuracutTheme.border, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    private var headerBar: some View {
        HStack {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [AuracutTheme.accentCyan, Color(hex: 0x0066FF)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 34, height: 34)
                    Image(systemName: "scissors")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.black)
                }
                Text("Auracut")
                    .font(.system(size: 24, weight: .bold, design: .rounded))
                    .foregroundStyle(AuracutTheme.textPrimary)
            }
            Spacer()
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    isGridView.toggle()
                }
            } label: {
                Image(systemName: isGridView ? "list.bullet" : "square.grid.2x2")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(AuracutTheme.textPrimary)
                    .frame(width: 38, height: 38)
                    .background(AuracutTheme.surface, in: RoundedRectangle(cornerRadius: 10))
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
    }

    private var newProjectBanner: some View {
        Button {
            newProjectName = "Project \(appState.projectSummaries.count + 1)"
            showingNewProjectSheet = true
        } label: {
            HStack(spacing: 14) {
                ZStack {
                    Circle()
                        .fill(Color.black.opacity(0.2))
                        .frame(width: 48, height: 48)
                    Image(systemName: "plus")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(.black)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("New Project")
                        .font(.system(size: 19, weight: .bold))
                        .foregroundStyle(.black)
                    Text("60/120fps Metal NLE • Multi-Track • AI Cutout")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.black.opacity(0.72))
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.black.opacity(0.75))
            }
            .padding(18)
            .background(
                LinearGradient(
                    colors: [AuracutTheme.accentCyan, Color(hex: 0x38F9D7)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                in: RoundedRectangle(cornerRadius: 18, style: .continuous)
            )
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
    }

    private var projectsHeader: some View {
        HStack {
            Text("Projects (\(appState.projectSummaries.count))")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(AuracutTheme.textSecondary)
            Spacer()
        }
        .padding(.horizontal, 16)
    }

    private var emptyStateView: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "film.stack")
                .font(.system(size: 46))
                .foregroundStyle(AuracutTheme.textMuted)
            Text("No Projects Yet")
                .font(.headline)
                .foregroundStyle(AuracutTheme.textPrimary)
            Text("Tap New Project above to start editing with Metal effects, keyframes, and auto-captions.")
                .font(.subheadline)
                .foregroundStyle(AuracutTheme.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 36)
            Spacer()
        }
    }

    private var newProjectSheet: some View {
        NavigationStack {
            ZStack {
                AuracutTheme.background.ignoresSafeArea()
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Project Name")
                            .font(.caption.bold())
                            .foregroundStyle(AuracutTheme.textSecondary)
                        TextField("My Edit", text: $newProjectName)
                            .padding(12)
                            .background(AuracutTheme.surface, in: RoundedRectangle(cornerRadius: 12))
                            .foregroundStyle(AuracutTheme.textPrimary)
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        Text("Canvas Aspect Ratio")
                            .font(.caption.bold())
                            .foregroundStyle(AuracutTheme.textSecondary)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 95), spacing: 10)], spacing: 10) {
                            ForEach(AspectRatioPreset.allCases) { preset in
                                Button {
                                    newAspectRatio = preset
                                    HapticManager.shared.selectionChanged()
                                } label: {
                                    VStack(spacing: 4) {
                                        Text(preset.rawValue)
                                            .font(.system(size: 15, weight: .bold))
                                        Text(preset.subtitle)
                                            .font(.system(size: 10))
                                            .foregroundStyle(AuracutTheme.textSecondary)
                                    }
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                                    .background(
                                        newAspectRatio == preset
                                            ? AuracutTheme.accentCyan.opacity(0.2)
                                            : AuracutTheme.surface,
                                        in: RoundedRectangle(cornerRadius: 12)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12)
                                            .stroke(
                                                newAspectRatio == preset ? AuracutTheme.accentCyan : AuracutTheme.border,
                                                lineWidth: 1.5
                                            )
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    Spacer()

                    Button {
                        let finalName = newProjectName.trimmingCharacters(in: .whitespacesAndNewlines)
                        showingNewProjectSheet = false
                        Task {
                            await appState.createNewProject(
                                name: finalName.isEmpty ? "Untitled Project" : finalName,
                                aspectRatio: newAspectRatio
                            )
                        }
                    } label: {
                        Text("Create & Open Studio")
                            .font(.headline)
                            .foregroundStyle(.black)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 15)
                            .background(AuracutTheme.accentCyan, in: RoundedRectangle(cornerRadius: 14))
                    }
                }
                .padding(20)
            }
            .navigationTitle("New Project")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { showingNewProjectSheet = false }
                }
            }
        }
        .presentationDetents([.medium])
    }
}

private struct ProjectGridCard: View {
    let summary: ProjectSummary
    let onOpen: () -> Void
    let onRename: () -> Void
    let onDuplicate: () -> Void
    let onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .bottomLeading) {
                Group {
                    if let url = summary.thumbnailURL, let uiImage = UIImage(contentsOfFile: url.path) {
                        Image(uiImage: uiImage)
                            .resizable()
                            .scaledToFill()
                    } else {
                        LinearGradient(
                            colors: [AuracutTheme.surfaceElevated, AuracutTheme.surface],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                        .overlay(
                            Image(systemName: "film")
                                .font(.title2)
                                .foregroundStyle(AuracutTheme.textMuted)
                        )
                    }
                }
                .frame(height: 126)
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                HStack(spacing: 6) {
                    Text(summary.formattedDuration)
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(.black.opacity(0.75), in: Capsule())
                    Text(summary.aspectRatio.rawValue)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(AuracutTheme.accentCyan)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(.black.opacity(0.75), in: Capsule())
                }
                .padding(8)
            }

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(summary.name)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(AuracutTheme.textPrimary)
                        .lineLimit(1)
                    Text("\(summary.formattedFileSize) • \(summary.updatedAt.formatted(date: .abbreviated, time: .shortened))")
                        .font(.system(size: 11))
                        .foregroundStyle(AuracutTheme.textSecondary)
                        .lineLimit(1)
                }
                Spacer()
                Menu {
                    Button(action: onRename) {
                        Label("Rename", systemImage: "pencil")
                    }
                    Button(action: onDuplicate) {
                        Label("Duplicate", systemImage: "plus.square.on.square")
                    }
                    Divider()
                    Button(role: .destructive, action: onDelete) {
                        Label("Delete Project", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .foregroundStyle(AuracutTheme.textSecondary)
                        .padding(6)
                }
            }
        }
        .padding(10)
        .background(AuracutTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(AuracutTheme.border, lineWidth: 1))
        .onTapGesture(perform: onOpen)
    }
}

private struct ProjectListRow: View {
    let summary: ProjectSummary

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if let url = summary.thumbnailURL, let uiImage = UIImage(contentsOfFile: url.path) {
                    Image(uiImage: uiImage).resizable().scaledToFill()
                } else {
                    AuracutTheme.surfaceElevated
                        .overlay(Image(systemName: "film").foregroundStyle(AuracutTheme.textMuted))
                }
            }
            .frame(width: 68, height: 48)
            .clipShape(RoundedRectangle(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 3) {
                Text(summary.name)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(AuracutTheme.textPrimary)
                HStack(spacing: 8) {
                    Text(summary.formattedDuration)
                    Text("•")
                    Text(summary.aspectRatio.rawValue)
                        .foregroundStyle(AuracutTheme.accentCyan)
                    Text("•")
                    Text(summary.formattedFileSize)
                }
                .font(.caption)
                .foregroundStyle(AuracutTheme.textSecondary)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundStyle(AuracutTheme.textMuted)
        }
        .padding(.vertical, 4)
    }
}
