import AppKit
import ApplicationCore
import EngineCore
import EngineMac
import Foundation

/// The Anthropic API key, for "Claude with the API key": the notes are written by Claude Code as with the
/// subscription, but paid per use on the key's account. Kept in the keychain, never in settings.json.
enum AnthropicKey {

    /// As console.anthropic.com gives it: "sk-ant-…", with no spaces
    static func looksValid(_ key: String) -> Bool {
        key.hasPrefix("sk-ant-") && key.count > 20 && !key.contains(where: \.isWhitespace)
    }

    enum Check {
        case valid
        /// Anthropic said no: a wrong or revoked key
        case refused(String)
        /// Not checked now (no network, the service down): saved anyway
        case unknown(String)
    }

    /// Asks Anthropic which models the key may use: nothing is billed for it.
    static func check(_ key: String) async -> Check {
        var request = URLRequest(url: URL(string: "https://api.anthropic.com/v1/models?limit=1")!)
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        request.timeoutInterval = 15
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            let message = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])
                .flatMap { $0["error"] as? [String: Any] }?["message"] as? String
            switch status {
            case 200: return .valid
            case 401, 403: return .refused(message ?? "code \(status)")
            default: return .unknown(message ?? "code \(status)")
            }
        } catch {
            return .unknown(error.localizedDescription)
        }
    }
}

/// The menu "Who writes the note" and the API key's windows.
extension AppModel {
    /// nil: Claude, then Codex when Claude cannot be used; "claude", "api" (Claude with the API key) or "codex".
    /// "api" without a key asks for it first.
    func chooseAssistant(_ choice: String?) {
        if choice == Assistant.claudeAPI.rawValue && !services.anthropic.exists {
            enterAPIKey(thenUse: true)
            objectWillChange.send()  // the window's choice goes back while the key is not there
            return
        }
        settings.assistant = choice
        settingsStore.save(settings)
        AppLog.write("who writes the note: \(choice.map { services.processing.assistant(for: $0).name } ?? "automatic")")
    }

    /// Asks for the key (pasted by the user), checks it with Anthropic and keeps it in the keychain.
    func enterAPIKey(thenUse: Bool = false) {
        let alert = NSAlert()
        alert.messageText = "Anthropic API key"
        alert.informativeText = "Paste it here: you create it at console.anthropic.com, under API Keys, and it starts with “sk-ant-”. "
            + "It stays in the Mac's Keychain, not in the settings file.\n\n"
            + "With the key the note is still written by Claude, with the same model, but you pay per use on the "
            + "key's account: the cost of each note goes in the log."
        let field = NSSecureTextField(string: "")
        field.frame = NSRect(x: 0, y: 0, width: 420, height: 24)
        field.placeholderString = "sk-ant-…"
        alert.accessoryView = field
        alert.addButton(withTitle: thenUse ? "Save and use" : "Save")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let key = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard AnthropicKey.looksValid(key) else {
            keyAlert("This does not look like an Anthropic API key", "Keys start with “sk-ant-”. Nothing was saved.")
            return
        }
        Task {
            let check = await AnthropicKey.check(key)
            if case .refused(let why) = check {
                AppLog.write("Anthropic API key refused: \(why)")
                keyAlert("Anthropic does not accept this key", "\(why)\n\nNothing was saved.")
                return
            }
            do {
                try services.anthropic.save(key)
            } catch {
                keyAlert("Could not save the key in the Keychain", error.localizedDescription)
                return
            }
            AppLog.write("Anthropic API key saved in the Keychain")
            objectWillChange.send()
            if thenUse {
                settings.assistant = Assistant.claudeAPI.rawValue
                settingsStore.save(settings)
                AppLog.write("who writes the note: \(Assistant.claudeAPI.name)")
            }
            var text = thenUse
                ? "From now on the notes, and the answers in the panel, are written by Claude with this key."
                : "It is in the Mac's Keychain."
            if case .unknown(let why) = check {
                text += "\n\nCould not test it right now (\(why)): if it does not work, the next note will tell."
            }
            keyAlert("Key saved", text)
        }
    }

    /// Deletes the key from the keychain (after asking); the notes go back to the automatic choice.
    func removeAPIKey() {
        let using = settings.assistant == Assistant.claudeAPI.rawValue
        let alert = NSAlert()
        alert.messageText = "Remove the Anthropic API key?"
        alert.informativeText = "It will be deleted from the Mac's Keychain."
            + (using ? " The notes go back to Claude with the subscription, then Codex if Claude does not work." : "")
        alert.addButton(withTitle: "Remove")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            try services.anthropic.remove()
        } catch {
            keyAlert("Could not remove the key from the Keychain", error.localizedDescription)
            return
        }
        AppLog.write("Anthropic API key removed from the Keychain")
        objectWillChange.send()
        if using {
            settings.assistant = nil
            settingsStore.save(settings)
        }
    }

    private func keyAlert(_ title: String, _ text: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        NSApp.activate()
        alert.runModal()
    }
}
