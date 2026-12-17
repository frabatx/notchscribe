import ApplicationCore
import EngineMac
import SwiftUI

struct SparkleSettings: View {
    @ObservedObject var updater: SparkleUpdates
    let current: String

    var body: some View {
        Section("Software updates") {
            LabeledContent("notchscribe \(current)") {
                Button(updater.needsAttention ? "Finish Update…" : "Check for Updates…") { updater.check() }
            }
            Toggle("Automatically check for updates", isOn: $updater.automatic)
            Toggle("Download updates automatically and install on quit", isOn: $updater.installOnQuit)
                .disabled(!updater.automatic)
            if let problem = updater.problem {
                Note(problem)
            } else if updater.installPending {
                Note("An update is ready. Finish calls, let processing complete and review drafts before quitting.")
            } else {
                Note("Checks GitHub for signed updates. Automatic installation waits until you quit notchscribe.")
            }
        }
    }
}

struct UpdateSettings: View {
    @ObservedObject var updates: UpdateController

    var body: some View {
        Section("Software updates") {
            HStack {
                Text("notchscribe \(updates.current)")
                Spacer()
                if updates.busy {
                    ProgressView().controlSize(.small)
                    Text(updates.state == .checking ? "Checking…" : "Downloading and verifying…")
                        .foregroundStyle(.secondary)
                } else {
                    Button("Check for Updates") { Task { await updates.check() } }
                }
            }
            if let release = updates.release, updates.state != .checking {
                HStack {
                    if case .verified(let file) = updates.state {
                        Label("Verified \(release.tag)", systemImage: "checkmark.seal")
                        Spacer()
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
                    } else {
                        Text("\(release.tag) available").fontWeight(.medium)
                        Spacer()
                        Link("What’s New", destination: release.notesURL)
                        Button("Download DMG") {
                            Task { await updates.download(to: .downloadsDirectory) }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(updates.busy)
                    }
                }
                if Bundle.main.object(forInfoDictionaryKey: "NotchscribeSourceBuild") as? Bool == true {
                    Note("Built from source. Rebuild with the same certificate to keep your local signature. The DMG uses a different signature.")
                } else if case .verified = updates.state {
                    Note("Saved in Downloads. Finish any calls, transcription and draft reviews before replacing the app manually.")
                }
            } else if updates.state == .checked {
                Label("You’re up to date.", systemImage: "checkmark.circle").foregroundStyle(.secondary)
            }
            if case .failed(let reason) = updates.state {
                Label(message(reason), systemImage: "exclamationmark.triangle")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            Toggle("Automatically check for updates", isOn: $updates.automatic)
            Note("Checks GitHub at launch and daily when enabled. No meeting data is sent. Downloads start only when you choose.")
        }
    }

    private func message(_ reason: UpdateError) -> String {
        switch reason {
        case .unavailable: "Couldn’t reach the release on GitHub. Try again later."
        case .invalidRelease: "This release has no verifiable download for this Mac. Check again later."
        case .integrity: "Verification failed. No file was saved. Check for updates again."
        case .couldNotSave: "Couldn’t save the verified file. Check free space and access to Downloads."
        }
    }
}

struct UpdateBanner: View {
    @ObservedObject var updates: UpdateController
    let show: () -> Void

    var body: some View {
        if let release = updates.banner {
            HStack(spacing: 8) {
                Image(systemName: "arrow.down.circle").foregroundStyle(.tint)
                Text("notchscribe \(release.tag) available").lineLimit(1)
                Spacer()
                Button("Later") { updates.remindLater() }.help("Remind me tomorrow")
                Button("View Update…", action: show)
            }
            .font(.callout)
        }
    }
}
