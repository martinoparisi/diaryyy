import SwiftUI

/// First-run tutorial: what diaryyy does, Screen Recording, second brain, Claude. Nothing is recorded until it is finished.
struct WelcomeView: View {
    let rec: Recorder
    @Environment(\.dismissWindow) private var dismissWindow
    // Saved, because granting Screen Recording requires a restart halfway through.
    @AppStorage("setupStep") private var step = 0
    @AppStorage("notesPath") private var notes = ""

    @State private var vaults: [String] = []
    @State private var granted = false
    @State private var claude = ClaudeSkill.Status.missing
    @State private var claudeFound = true
    @State private var error: String?
    @State private var copied = false
    @State private var login = false

    private let last = 4
    private let prompt = "/diaryyy riassumi la mia giornata"

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            switch step {
            case 1: permission
            case 2: secondBrain
            case 3: connectClaude
            case 4: done
            default: intro
            }
            if let error { Text(error).foregroundStyle(.red) }
            Spacer(minLength: 0)
            Divider()
            HStack {
                Text("Passo \(step + 1) di \(last + 1)").foregroundStyle(.secondary)
                Spacer()
                if step > 0 { Button("Indietro") { go(step - 1) } }
                Button(step < last ? "Continua" : rec.setupDone ? "Fine" : "Inizia a registrare") {
                    step < last ? go(step + 1) : finish()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 520, height: 440)
        .onAppear {
            login = rec.launchAtLogin || (!rec.setupDone && Bundle.main.bundlePath.hasPrefix("/Applications/"))
            vaults = Obsidian.vaults()
        }
        .task {
            // A menu bar app is not brought to the front by itself, and the plain activate() is only a request.
            NSApp.activate(ignoringOtherApps: true)
            // The permission and the skill can change outside the app while the window is open.
            while !Task.isCancelled {
                refresh()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    // MARK: Steps

    @ViewBuilder private var intro: some View {
        header("book.closed", "Benvenuto in diaryyy")
        Text("diaryyy tiene un diario di quello che fai sul Mac. Ogni 5 secondi legge il testo della finestra in primo piano, aggiunge quello che copi e scrive tutto in un file Markdown al giorno, in ~/diaryyy.")
        Text("Le immagini non vengono salvate e il diario resta sul tuo Mac. Contiene però in chiaro quello che leggi: trattalo come un dato sensibile. I password manager più comuni sono già esclusi e puoi escludere altre app dal menu.")
        Text("In pochi passi colleghi il tuo second brain e Claude. Finché non finisci, non viene registrato niente.")
    }

    @ViewBuilder private var permission: some View {
        header("rectangle.dashed.badge.record", "Registrazione schermo")
        Text("Per leggere il testo delle finestre serve il permesso Registrazione schermo di macOS.")
        if granted {
            ok("Permesso concesso")
        } else {
            Text("1. Premi Concedi permesso e attiva diaryyy nelle Impostazioni di Sistema.\n2. Riavvia diaryyy: il tutorial riparte da qui.")
            HStack {
                Button("Concedi permesso") { CGRequestScreenCaptureAccess() }
                Button("Apri Impostazioni") { Recorder.openPermissionSettings() }
                Button("Riavvia diaryyy") { rec.relaunch() }
            }
        }
    }

    @ViewBuilder private var secondBrain: some View {
        header("brain", "Il tuo second brain")
        Text("Scegli la cartella dove tieni le note, per esempio un vault di Obsidian. Quando glielo chiedi, Claude ci salva i riassunti delle tue giornate. Il diario completo resta in ~/diaryyy.")
        Picker("Cartella", selection: $notes) {
            ForEach(choices, id: \.self) { path in
                Text((path as NSString).abbreviatingWithTildeInPath).lineLimit(1).truncationMode(.middle).tag(path)
            }
            Text("Nessuna, uso solo il diario").tag("")
        }
        .pickerStyle(.radioGroup)
        .labelsHidden()
        Button("Scegli un'altra cartella…") { chooseFolder() }
    }

    @ViewBuilder private var connectClaude: some View {
        header("sparkles", "Collega Claude")
        Text("diaryyy installa una skill per Claude Code in ~/.claude/skills/diaryyy, che gli spiega dove trovare il diario\(notes.isEmpty ? "" : " e il tuo second brain"). Funziona nel terminale e nella scheda Code dell'app Claude, non in chat o Cowork.")
        Text("Le parti di diario che Claude legge vengono inviate ad Anthropic. diaryyy da solo non invia niente.")
            .foregroundStyle(.secondary)
        if !claudeFound {
            HStack {
                Text("Claude Code non sembra installato.")
                Link("Come installarlo", destination: URL(string: "https://code.claude.com/docs/en/setup")!)
            }
        }
        HStack {
            switch claude {
            case .missing: Button("Collega Claude Code") { install() }
            case .outdated: Button("Aggiorna il collegamento") { install() }
            case .installed: ok("Claude Code collegato")
            }
            if claude != .missing { Button("Scollega") { attempt { try ClaudeSkill.remove() } } }
        }
        if claude == .outdated {
            Text("La skill installata è diversa da quella attuale. Aggiornandola viene sovrascritta.").foregroundStyle(.secondary)
        }
        if claude == .installed {
            Text("Per provarla, apri Claude Code e scrivi:")
            HStack {
                Text(prompt).font(.body.monospaced()).textSelection(.enabled)
                Button(copied ? "Copiato" : "Copia") {
                    NSPasteboard.general.clearContents()
                    copied = NSPasteboard.general.setString(prompt, forType: .string)
                }
            }
        }
    }

    @ViewBuilder private var done: some View {
        header("checkmark.circle", granted ? "Tutto pronto" : "Quasi pronto")
        summary(granted, "Registrazione schermo concessa", "Registrazione schermo mancante: il testo delle finestre non verrà letto")
        summary(!notes.isEmpty, "Second brain: \((notes as NSString).abbreviatingWithTildeInPath)", "Nessun second brain collegato")
        summary(claude == .installed, "Claude Code collegato", claude == .outdated ? "Collegamento a Claude Code da aggiornare" : "Claude Code non collegato")
        Toggle("Avvia diaryyy al login", isOn: $login)
        Text("diaryyy vive nella barra dei menu: da lì metti in pausa, escludi app e riapri questo tutorial.")
    }

    // MARK: Pieces

    private func header(_ icon: String, _ title: String) -> some View {
        Label(title, systemImage: icon).font(.title.bold())
    }

    private func ok(_ text: String) -> some View {
        Label(text, systemImage: "checkmark.circle.fill").foregroundStyle(.green)
    }

    @ViewBuilder private func summary(_ isOK: Bool, _ yes: String, _ no: String) -> some View {
        if isOK { ok(yes) } else { Label(no, systemImage: "minus.circle").foregroundStyle(.secondary) }
    }

    // MARK: Actions

    /// Detected vaults, plus the chosen folder if it is not one of them.
    private var choices: [String] {
        let shown = Array(vaults.prefix(4))
        return notes.isEmpty || shown.contains(notes) ? shown : shown + [notes]
    }

    private func refresh() {
        granted = rec.hasPermission
        claude = ClaudeSkill.status(ClaudeSkill.text(notes: notes))
        claudeFound = FileManager.default.fileExists(atPath: ClaudeSkill.claudeFolder.path)
    }

    private func go(_ to: Int) {
        error = nil
        copied = false
        step = to
        refresh()
    }

    private func attempt(_ action: () throws -> Void) {
        do { try action(); error = nil } catch { self.error = error.localizedDescription }
        refresh()
    }

    private func install() {
        attempt { try ClaudeSkill.install(ClaudeSkill.text(notes: notes)) }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Scegli"
        if panel.runModal() == .OK, let url = panel.url { notes = url.path }
    }

    private func finish() {
        if login != rec.launchAtLogin { rec.launchAtLogin = login }
        rec.setupDone = true
        step = 0
        dismissWindow(id: "welcome")
    }
}
