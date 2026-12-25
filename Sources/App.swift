import SwiftUI

@main
struct DiaryyyApp: App {
    @State private var rec = Recorder()

    var body: some Scene {
        MenuBarExtra {
            MenuContent(rec: rec)
        } label: {
            Image(systemName: rec.paused ? "pause.circle" : rec.current.isEmpty ? "circle.dashed" : "record.circle")
        }
    }
}

struct MenuContent: View {
    @Bindable var rec: Recorder

    var body: some View {
        if !rec.hasPermission {
            Button("Concedi Registrazione schermo…") {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
            }
            Text("Poi esci e riapri diaryyy")
            Divider()
        }
        Text(rec.paused ? "In pausa" : rec.current.isEmpty ? "In attesa" : "Registro: \(rec.current)")
        if let e = rec.lastError { Text("Errore: \(e)") }
        Button(rec.paused ? "Riprendi" : "Pausa") { rec.paused.toggle() }
        Divider()
        if !rec.frontApp.isEmpty, !rec.excluded.contains(rec.frontApp) {
            Button("Escludi \(rec.frontApp)") { rec.excluded.append(rec.frontApp) }
        }
        Menu("App escluse") {
            ForEach(rec.excluded, id: \.self) { name in
                Button("Riattiva \(name)") { rec.excluded.removeAll { $0 == name } }
            }
        }
        Toggle("Avvia al login", isOn: $rec.launchAtLogin)
        Button("Apri cartella") { NSWorkspace.shared.open(Journal.root) }
        Divider()
        Button("Esci") { NSApp.terminate(nil) }
    }
}
