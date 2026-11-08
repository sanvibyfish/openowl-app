import AppKit
import Foundation

// MARK: - Worktree archive

@MainActor
enum WorktreeArchive {
    static func archive(wt: ProjectItem, projectStore: ProjectStore) async {
        guard projectStore.beginArchivingWorktree(id: wt.id) else { return }
        defer { projectStore.endArchivingWorktree(id: wt.id) }

        guard let parentID = wt.worktreeOf,
              let parent = projectStore.projects.first(where: { $0.id == parentID }) else {
            WorktreeAlert.present(
                title: "Archive failed",
                message: "Could not archive \"\(wt.worktreeBranch ?? wt.name)\" because its parent project is missing."
            )
            return
        }

        if projectStore.activeProjectID == wt.id {
            guard projectStore.activateProject(id: parentID) else { return }
        }

        let parentGit = GitService(workingDirectory: parent.url)
        do {
            // A worktree whose directory is already gone has no uncommitted work
            // to protect, and git cannot run in a missing working directory —
            // without this check the throw would hit the fail-closed branch and
            // make a stale registration impossible to clear from the UI.
            let worktreeExists = FileManager.default.fileExists(atPath: wt.path)
            if worktreeExists, try await parentGit.isRegisteredWorktree(path: wt.path) {
                let dirty: Bool
                do {
                    dirty = try await GitService.hasUncommittedChanges(at: wt.url)
                } catch {
                    // Fail closed. `removeWorktree` runs `git worktree remove
                    // --force`, so proceeding without knowing whether the tree
                    // is dirty deletes uncommitted work with no confirmation
                    // and no way to recover it.
                    AppLogger.log(
                        "worktree",
                        "uncommitted-changes check failed path=%@ error=%@",
                        wt.path,
                        error.localizedDescription
                    )
                    WorktreeAlert.present(
                        title: "Archive cancelled",
                        message: """
                        Could not check whether "\(wt.worktreeBranch ?? wt.name)" has uncommitted changes.

                        \(error.localizedDescription)

                        Archiving was cancelled so nothing is lost.
                        """
                    )
                    return
                }
                if dirty {
                    let proceed = WorktreeAlert.confirm(
                        title: "Archive worktree?",
                        message: "\"\(wt.worktreeBranch ?? wt.name)\" has uncommitted changes.\n\nArchive this worktree anyway?",
                        primary: "Archive"
                    )
                    guard proceed else { return }
                }
            }

            let outcome = try await parentGit.removeWorktree(path: wt.path)
            if outcome == .unregisteredPath {
                let shouldTrash = WorktreeAlert.confirm(
                    title: "Worktree registration missing",
                    message: "\"\(wt.worktreeBranch ?? wt.name)\" is no longer registered as a Git worktree, but its folder still exists and may contain files.\n\nMove the folder to Trash and remove it from OpenOwl?",
                    primary: "Move to Trash"
                )
                guard shouldTrash else { return }

                let worktreeURL = wt.url
                try await Task.detached(priority: .userInitiated) {
                    try FileManager.default.trashItem(
                        at: worktreeURL,
                        resultingItemURL: nil
                    )
                }.value
            }
        } catch {
            WorktreeAlert.present(
                title: "Archive failed",
                message: "Could not archive \"\(wt.worktreeBranch ?? wt.name)\".\n\n\(error.localizedDescription)"
            )
            return
        }

        projectStore.removeWorktreeProject(id: wt.id)
    }

}

/// Modal helpers shared by the worktree flows (create / archive / rename).
@MainActor
enum WorktreeAlert {
    static func present(title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .critical
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    static func confirm(title: String, message: String, primary: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.addButton(withTitle: primary)
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }
}

/// Runs a worktree creation and surfaces failure — the reporting lives next to
/// the flow rather than in a View.
@MainActor
func createWorktreeReportingFailure(for project: ProjectItem, in projectStore: ProjectStore) async {
    do {
        try await projectStore.createWorktree(for: project)
    } catch {
        AppLogger.log(
            "worktree",
            "create failed root=%@ error=%@",
            project.displayName,
            error.localizedDescription
        )
        WorktreeAlert.present(
            title: "New worktree failed",
            message: "Could not create a worktree for \"\(project.displayName)\".\n\n\(error.localizedDescription)"
        )
    }
}

/// Asks for a new branch name and renames the worktree's branch.
@MainActor
func promptRenameWorktree(_ wt: ProjectItem, in projectStore: ProjectStore) {
    let alert = NSAlert()
    alert.messageText = "Rename branch"
    alert.informativeText = "New branch name for \"\(wt.worktreeBranch ?? wt.name)\":"
    alert.alertStyle = .informational
    alert.addButton(withTitle: "Rename")
    alert.addButton(withTitle: "Cancel")

    let field = NSTextField(string: wt.worktreeBranch ?? wt.name)
    field.frame = NSRect(x: 0, y: 0, width: 240, height: 24)
    alert.accessoryView = field
    alert.window.initialFirstResponder = field

    guard alert.runModal() == .alertFirstButtonReturn else { return }
    let trimmed = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }

    Task {
        do {
            try await projectStore.renameWorktreeProject(id: wt.id, newBranch: trimmed)
        } catch {
            AppLogger.log("worktree", "rename failed id=%@ error=%@", wt.id, error.localizedDescription)
            WorktreeAlert.present(title: "Rename failed", message: error.localizedDescription)
        }
    }
}
