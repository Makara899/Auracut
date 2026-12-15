import Foundation
import UIKit

/// Manages non-destructive local JSON persistence (`Codable`) and project media directories.
public actor ProjectPersistenceManager {
    public static let shared = ProjectPersistenceManager()

    private let fileManager = FileManager.default
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init() {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        self.encoder = enc

        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        self.decoder = dec
    }

    public nonisolated var projectsRootURL: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        return docs.appendingPathComponent("AuracutProjects", isDirectory: true)
    }

    public nonisolated func projectDirectory(for projectId: UUID) -> URL {
        projectsRootURL.appendingPathComponent(projectId.uuidString, isDirectory: true)
    }

    public nonisolated func mediaDirectory(for projectId: UUID) -> URL {
        projectDirectory(for: projectId).appendingPathComponent("Media", isDirectory: true)
    }

    public nonisolated func resolveMediaURL(relativePath: String?, projectId: UUID) -> URL? {
        guard let relativePath, !relativePath.isEmpty else { return nil }
        if relativePath.hasPrefix("/") {
            return URL(fileURLWithPath: relativePath)
        }
        return mediaDirectory(for: projectId).appendingPathComponent(relativePath)
    }

    private func ensureDirectories(for projectId: UUID) throws {
        try fileManager.createDirectory(at: mediaDirectory(for: projectId), withIntermediateDirectories: true)
    }

    /// Saves the full timeline state to `project.json` atomically.
    public func save(_ project: Project) throws {
        try ensureDirectories(for: project.id)
        var updated = project
        updated.updatedAt = Date()
        let jsonURL = projectDirectory(for: updated.id).appendingPathComponent("project.json")
        let data = try encoder.encode(updated)
        try data.write(to: jsonURL, options: [.atomic])
    }

    /// Loads a project by UUID.
    public func load(projectId: UUID) throws -> Project {
        let jsonURL = projectDirectory(for: projectId).appendingPathComponent("project.json")
        let data = try Data(contentsOf: jsonURL)
        return try decoder.decode(Project.self, from: data)
    }

    /// Lists all saved local projects with metadata, duration, aspect ratio, and disk usage.
    public func listProjectSummaries() -> [ProjectSummary] {
        guard fileManager.fileExists(atPath: projectsRootURL.path),
              let folders = try? fileManager.contentsOfDirectory(at: projectsRootURL, includingPropertiesForKeys: nil) else {
            return []
        }

        var summaries: [ProjectSummary] = []
        for folder in folders {
            let jsonURL = folder.appendingPathComponent("project.json")
            guard let data = try? Data(contentsOf: jsonURL),
                  let project = try? decoder.decode(Project.self, from: data) else {
                continue
            }
            let size = directorySizeBytes(at: folder)
            let thumbURL: URL? = project.thumbnailRelativePath.flatMap {
                projectDirectory(for: project.id).appendingPathComponent($0)
            }
            summaries.append(
                ProjectSummary(
                    id: project.id,
                    name: project.name,
                    updatedAt: project.updatedAt,
                    duration: project.duration,
                    aspectRatio: project.aspectRatio,
                    fileSizeBytes: size,
                    thumbnailURL: thumbURL
                )
            )
        }
        return summaries.sorted { $0.updatedAt > $1.updatedAt }
    }

    /// Copies an imported media asset into the project's local Media directory for non-destructive editing.
    public func importMedia(from sourceURL: URL, into projectId: UUID, preferredExtension: String? = nil) throws -> String {
        try ensureDirectories(for: projectId)
        let ext = preferredExtension ?? (sourceURL.pathExtension.isEmpty ? "mov" : sourceURL.pathExtension)
        let filename = "\(UUID().uuidString).\(ext)"
        let destination = mediaDirectory(for: projectId).appendingPathComponent(filename)

        let needsSecurityScope = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if needsSecurityScope { sourceURL.stopAccessingSecurityScopedResource() }
        }
        try fileManager.copyItem(at: sourceURL, to: destination)
        return filename
    }

    /// Saves a project preview thumbnail to disk and returns its relative path.
    public func saveThumbnail(_ image: UIImage, for projectId: UUID) throws -> String {
        try ensureDirectories(for: projectId)
        let filename = "thumbnail.jpg"
        let destination = projectDirectory(for: projectId).appendingPathComponent(filename)
        guard let data = image.jpegData(compressionQuality: 0.8) else {
            throw CocoaError(.fileWriteUnknown)
        }
        try data.write(to: destination, options: [.atomic])
        return filename
    }

    /// Deletes a project and all its local media.
    public func deleteProject(projectId: UUID) throws {
        let dir = projectDirectory(for: projectId)
        if fileManager.fileExists(atPath: dir.path) {
            try fileManager.removeItem(at: dir)
        }
    }

    /// Renames a saved project on disk.
    public func renameProject(projectId: UUID, newName: String) throws {
        var project = try load(projectId: projectId)
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        project.name = trimmed
        try save(project)
    }

    /// Duplicates a saved project and its media directory into a brand-new UUID.
    public func duplicateProject(projectId: UUID) throws -> Project {
        var copy = try load(projectId: projectId)
        let sourceDir = projectDirectory(for: projectId)
        copy.id = UUID()
        copy.name = "\(copy.name) Copy"
        copy.createdAt = Date()
        copy.updatedAt = Date()

        let destDir = projectDirectory(for: copy.id)
        try fileManager.copyItem(at: sourceDir, to: destDir)
        try save(copy)
        return copy
    }

    /// Removes orphaned media files (deleted clips, old reversed/FX renders) to keep iPhone storage clean.
    public func cleanupUnusedMedia(for project: Project) {
        let mediaDir = mediaDirectory(for: project.id)
        guard let files = try? fileManager.contentsOfDirectory(atPath: mediaDir.path) else { return }

        var referenced = Set<String>()
        for track in project.tracks {
            for clip in track.clips {
                if let p = clip.mediaRelativePath { referenced.insert(p) }
                if let r = clip.reversedMediaRelativePath { referenced.insert(r) }
                if let fx = clip.processedAudioRelativePath { referenced.insert(fx) }
            }
        }

        for file in files where !referenced.contains(file) {
            try? fileManager.removeItem(at: mediaDir.appendingPathComponent(file))
        }
    }

    private func directorySizeBytes(at url: URL) -> Int64 {
        guard let enumerator = fileManager.enumerator(
            at: url,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return 0
        }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            if let size = try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                total += Int64(size)
            }
        }
        return total
    }
}
