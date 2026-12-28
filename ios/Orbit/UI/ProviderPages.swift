import SwiftUI

/// Which AI Orbit thinks with, and everything that one needs. Used in the settings and the first-time setup.
struct AIChoice: View {
    let companion: Companion
    @Bindable var settings: Settings
    /// The first-time setup asks for the permission itself, a step later.
    var asksPermission = true

    var body: some View {
        let s = settings
        Section(s.t("Talks through", "Spricht über")) {
            Picker(s.t("AI", "KI"), selection: $settings.provider) {
                ForEach(ProviderKind.allCases) { Text(s.name(of: $0)).tag($0.rawValue) }
            }
            .pickerStyle(.menu)
            .listRowBackground(Theme.panel)
            Note(about)
        }
        switch s.providerKind {
        case .gemini:
            Section(s.t("Gemini key", "Gemini-Schlüssel")) {
                KeyField(settings: settings)
                if asksPermission { Field(title: s.t("Live model", "Live-Modell"), about: s.t("Leave it unless Google renames it.", "Nur ändern, wenn Google es umbenennt."), text: $settings.geminiModel) }
            }
        case .claude: claude
        case .chatGPT: ChatGPTSetup(ai: companion.chatGPT, settings: settings)
        case .nvidia: nvidia
        case .ollama: ollama
        case .nova: NovaSetup(companion: companion, settings: settings)
        }
        if !s.providerKind.isLive {
            if asksPermission { SpeechPermission(companion: companion, settings: settings) }
            TextVoice(companion: companion, settings: settings)
        }
    }

    private var about: String {
        let s = settings
        let words = s.t("This iPhone turns your speech into text; only the text goes ", "Dieses iPhone macht aus deiner Sprache Text; nur der Text geht ")
        return switch s.providerKind {
        case .gemini: s.t("Your voice goes to Google during a conversation, and a real voice comes straight back. The fastest and most natural.", "Deine Stimme geht während eines Gesprächs an Google, und eine echte Stimme kommt direkt zurück. Am schnellsten und natürlichsten.")
        case .claude: words + s.t("to Anthropic, with your own key.", "an Anthropic, mit deinem eigenen Schlüssel.")
        case .chatGPT: words + s.t("to OpenAI and counts towards your own ChatGPT plan.", "an OpenAI und zählt zu deinem eigenen ChatGPT-Plan.")
        case .nvidia: words + s.t("to NVIDIA, which hosts open models. A free key has a limit per minute.", "an NVIDIA, wo offene Modelle laufen. Ein kostenloser Schlüssel hat ein Limit pro Minute.")
        case .ollama: words + s.t("to a model on your own computer (or Ollama's cloud).", "an ein Modell auf deinem eigenen Rechner (oder in der Ollama-Cloud).")
        case .nova: words + s.t("to your own Hermes server, with its memory, tools and MCP servers.", "an deinen eigenen Hermes-Server mit seinem Gedächtnis, seinen Werkzeugen und MCP-Servern.")
        }
    }

    @ViewBuilder private var claude: some View {
        let s = settings
        Section("Claude") {
            Field(title: s.t("API key", "API-Schlüssel"), about: s.t("Kept in this iPhone's Keychain.", "Liegt im Schlüsselbund dieses iPhones."), prompt: s.t("Paste it here", "Hier einfügen"), secret: true, text: $settings.claudeKey)
            Link(s.t("Get a key in the Claude Console", "Schlüssel in der Claude Console holen"), destination: URL(string: "https://platform.claude.com/settings/keys")!).listRowBackground(Theme.panel)
            Note(s.t("Max, Ultra and Team plans include monthly API credit. Claim it once on claude.ai under Settings › Billing, in a browser, and take the key from the same organization.",
                     "Max, Ultra und Team enthalten monatliches API-Guthaben. Hol es einmalig im Browser auf claude.ai unter Einstellungen › Abrechnung ab und nimm den Schlüssel aus derselben Organisation."))
            if !s.claudeKey.isEmpty {
                ModelChoice(ai: companion.claude, settings: settings, model: $settings.claudeModel)
                TryButton(s.t("Test Claude", "Claude testen")) { try await companion.claude.test() }.id(s.claudeModel)
            }
        }
    }

    @ViewBuilder private var nvidia: some View {
        let s = settings
        Section("NVIDIA") {
            Field(title: s.t("API key", "API-Schlüssel"), about: s.t("Starts with nvapi-. Kept in this iPhone's Keychain.", "Beginnt mit nvapi-. Liegt im Schlüsselbund dieses iPhones."), prompt: s.t("Paste it here", "Hier einfügen"), secret: true, text: $settings.nvidiaKey)
            Link(s.t("Get a free key from NVIDIA", "Kostenlosen Schlüssel bei NVIDIA holen"), destination: URL(string: "https://build.nvidia.com/settings/api-keys")!).listRowBackground(Theme.panel)
            if !s.nvidiaKey.isEmpty {
                ModelChoice(ai: companion.nvidia, settings: settings, model: $settings.nvidiaModel)
                TryButton(s.t("Test NVIDIA", "NVIDIA testen")) { try await companion.nvidia.test() }.id(s.nvidiaModel)
            }
        }
    }

    @ViewBuilder private var ollama: some View {
        let s = settings
        Section("Ollama") {
            Field(title: s.t("Address", "Adresse"), about: s.t("Your computer on the same Wi-Fi, or https://ollama.com for the cloud.", "Dein Rechner im selben WLAN, oder https://ollama.com für die Cloud."), prompt: "192.168.1.5:11434", keyboard: .URL, text: $settings.ollamaAddress)
            Field(title: s.t("Key", "Schlüssel"), about: s.t("Only for the cloud.", "Nur für die Cloud."), secret: true, text: $settings.ollamaKey)
            Note(s.t("On a Mac, Ollama only answers the Mac itself at first. Run this once in Terminal, then restart Ollama: launchctl setenv OLLAMA_HOST \"0.0.0.0:11434\". Anyone on your Wi-Fi can then use it.",
                     "Auf dem Mac antwortet Ollama zuerst nur dem Mac selbst. Gib das einmal im Terminal ein und starte Ollama neu: launchctl setenv OLLAMA_HOST \"0.0.0.0:11434\". Danach kann es jeder in deinem WLAN benutzen."))
            if companion.ollama.problem == nil {
                ModelChoice(ai: companion.ollama, settings: settings, model: $settings.ollamaModel)
                TryButton(s.t("Test Ollama", "Ollama testen")) { try await companion.ollama.test() }.id(s.ollamaModel)
            }
        }
    }
}

/// Picks a model from what the service offers right now.
private struct ModelChoice: View {
    let ai: any ModelAI
    let settings: Settings
    @Binding var model: String
    @State private var list: [AIModel] = []
    @State private var problem = ""

    var body: some View {
        let s = settings
        Picker(s.t("Model", "Modell"), selection: $model) {
            if model.isEmpty { Text(s.t("Choose automatically", "Automatisch wählen")).tag("") }
            if !model.isEmpty, !list.contains(where: { $0.id == model }) { Text(model).tag(model) }
            ForEach(list) { Text($0.name).tag($0.id) }
        }
        .pickerStyle(.menu)
        .listRowBackground(Theme.panel)
        .task { await load() }
        if !problem.isEmpty {
            Note(problem, Theme.warn)
            Button(s.t("Load the models again", "Modelle neu laden")) { Task { await load() } }.listRowBackground(Theme.panel)
        }
    }

    private func load() async {
        do { list = try await ai.models(); problem = list.isEmpty ? settings.t("No suitable model there yet", "Dort gibt es noch kein passendes Modell") : "" }
        catch { if !Task.isCancelled { problem = error.localizedDescription } }
    }
}

private struct ChatGPTSetup: View {
    let ai: ChatGPTAI
    @Bindable var settings: Settings
    @State private var problem = ""
    @State private var welcome = false

    var body: some View {
        let s = settings, login = ai.login
        Section("ChatGPT") {
            if let account = login.account, account.usable {
                LabeledContent(s.t("Using your ChatGPT plan", "Nutzt deinen ChatGPT-Plan"), value: account.email).listRowBackground(Theme.panel)
                Link(s.t("Manage usage", "Nutzung verwalten"), destination: URL(string: "https://chatgpt.com/settings/usage")!).listRowBackground(Theme.panel)
                ModelChoice(ai: ai, settings: settings, model: $settings.chatGPTModel).id(account.clientId)
                TryButton(s.t("Test ChatGPT", "ChatGPT testen")) { try await ai.test() }.id(s.chatGPTModel)
                Button(s.t("Sign out", "Abmelden"), role: .destructive) {
                    Task { problem = await login.signOut() ? "" : s.t("Signed out here. To be sure, also disconnect Orbit in ChatGPT's settings.", "Hier abgemeldet. Trenne Orbit zur Sicherheit auch in den ChatGPT-Einstellungen.") }
                }
                .listRowBackground(Theme.panel)
            } else {
                Note(s.t("Use your ChatGPT plan in Orbit. You sign in on OpenAI's own page; Orbit never sees your password.", "Nutze deinen ChatGPT-Plan in Orbit. Du meldest dich auf OpenAIs eigener Seite an; Orbit sieht dein Passwort nie."))
                Button { signIn() } label: {
                    HStack { Text(s.t("Continue with ChatGPT", "Weiter mit ChatGPT")); if login.busy { ProgressView().controlSize(.small) } }
                }
                .disabled(login.busy)
                .listRowBackground(Theme.panel)
                if login.account != nil { Button(s.t("Use another account", "Anderes Konto verwenden")) { signIn(another: true) }.disabled(login.busy).listRowBackground(Theme.panel) }
            }
            if !problem.isEmpty { Note(problem, Theme.warn) }
        }
        .alert(s.t("You're using your ChatGPT plan", "Du nutzt deinen ChatGPT-Plan"), isPresented: $welcome) {
            Button(s.t("Got it", "Verstanden")) {}
        } message: {
            Text(s.t("What you ask Orbit counts towards your ChatGPT plan. You can manage that in ChatGPT's settings.", "Was du Orbit fragst, zählt zu deinem ChatGPT-Plan. Verwalten kannst du das in den ChatGPT-Einstellungen."))
        }
    }

    private func signIn(another: Bool = false) {
        let first = ai.login.account == nil
        problem = ""
        Task {
            do { try await ai.login.signIn(another: another); welcome = first }
            catch {
                let cancelled = (error as NSError).domain == "com.apple.AuthenticationServices.WebAuthenticationSession"
                problem = cancelled ? settings.t("Sign-in cancelled", "Anmeldung abgebrochen") : error.localizedDescription
            }
        }
    }
}

private struct SpeechPermission: View {
    let companion: Companion
    let settings: Settings
    @State private var allowed = SpeechEar.allowed

    var body: some View {
        let s = settings
        if !allowed {
            Section(s.t("Understanding you", "Dich verstehen")) {
                Button(s.t("Allow speech recognition", "Spracherkennung erlauben")) {
                    Task { allowed = await SpeechEar.askPermission(); if allowed { companion.applySettings() } else { openSystemSettings() } }
                }
                .listRowBackground(Theme.panel)
                Note(s.t("Needed so this iPhone can understand you.", "Nötig, damit dieses iPhone dich versteht."))
            }
        } else if let why = SpeechEar.problem(SpeechEar.locale(s)) { Section { Note(why, Theme.warn) } }
    }
}

/// The voice of every AI that only writes.
private struct TextVoice: View {
    let companion: Companion
    @Bindable var settings: Settings
    @State private var eleven: [Voices.ElevenVoice] = []

    var body: some View {
        let s = settings
        Section(s.t("Voice", "Stimme")) {
            Picker(s.t("Voice", "Stimme"), selection: $settings.novaVoice) {
                Text("ElevenLabs").tag(NovaVoiceKind.elevenLabs.rawValue)
                Text("iPhone").tag(NovaVoiceKind.device.rawValue)
            }
            .pickerStyle(.segmented)
            .listRowBackground(Theme.panel)
            if s.novaVoice == NovaVoiceKind.device.rawValue {
                Picker(s.t("Which one", "Welche"), selection: $settings.novaDeviceVoice) {
                    Text(s.t("Best available", "Beste verfügbare")).tag("")
                    ForEach(DeviceVoice.voices(SpeechEar.locale(s)), id: \.identifier) { Text($0.name + ($0.quality == .default ? "" : " ★")).tag($0.identifier) }
                }
                .listRowBackground(Theme.panel)
                Note(s.t("Better voices: iOS Settings → Accessibility → Spoken Content → Voices.", "Bessere Stimmen: iOS-Einstellungen → Bedienungshilfen → Gesprochene Inhalte → Stimmen."))
            } else {
                Field(title: s.t("ElevenLabs key", "ElevenLabs-Schlüssel"), about: s.t("Without one, the iPhone's own voice speaks.", "Ohne ihn spricht die Stimme des iPhones."), prompt: s.t("Paste it here", "Hier einfügen"), secret: true, text: $settings.elevenKey)
                if s.elevenKey.isEmpty {
                    Link(s.t("Get a key from ElevenLabs", "Schlüssel bei ElevenLabs holen"), destination: URL(string: "https://elevenlabs.io/app/settings/api-keys")!).listRowBackground(Theme.panel)
                } else {
                    TryButton(s.t("Load my voices", "Meine Stimmen laden")) {
                        eleven = try await companion.voices.elevenVoices()
                        if s.elevenVoice.isEmpty { s.elevenVoice = eleven.first?.id ?? "" }
                        return s.t("\(eleven.count) voices", "\(eleven.count) Stimmen")
                    }
                    if eleven.isEmpty { Field(title: s.t("Voice ID", "Stimmen-ID"), about: s.t("Empty: the first of your voices.", "Leer: die erste deiner Stimmen."), text: $settings.elevenVoice) } else {
                        Picker(s.t("Which one", "Welche"), selection: $settings.elevenVoice) {
                            if !eleven.contains(where: { $0.id == s.elevenVoice }) { Text(s.elevenVoice).tag(s.elevenVoice) }
                            ForEach(eleven) { Text($0.name).tag($0.id) }
                        }
                        .listRowBackground(Theme.panel)
                    }
                }
            }
            Button(s.t("Hear it", "Anhören")) { companion.voices.novaSample() }.listRowBackground(Theme.panel)
            if !companion.voices.problem.isEmpty { Note(companion.voices.problem, Theme.warn) }
        }
    }
}
