import SwiftUI
import UIKit

struct ContentView: View {
    @EnvironmentObject var band: BandManager
    @State private var showingScanner = false
    @State private var callsEnabled = CallMonitor.shared.enabled
    @AppStorage("calls.extraPopup") private var extraCallPopup = true
    @State private var missedCalls = CallMonitor.shared.notifyMissed
    @State private var keepAlive = KeepAlive.shared.enabled

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    Image("RoseHero").resizable().scaledToFit().accessibilityHidden(true)
                    Text("Meine Fit3").font(.largeTitle.bold())
                    Text(band.phase == .noBand ? "Bereit zum Koppeln" : band.phase.rawValue)
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 15).padding(.vertical, 8)
                        .background(.white.opacity(0.7), in: Capsule())
                    if let name = band.bandName { Text(name).font(.headline) }
                    if let version = band.softwareVersion { Text("Firmware \(version)").font(.caption) }
                    if let battery = band.battery {
                        Label("\(battery.percent) %", systemImage: batteryIcon(battery.percent))
                    }
                    VStack(spacing: 12) {
                        Button { showingScanner = true } label: {
                            Text(band.hasSavedBand ? "Band auswählen" : "Fit3 verbinden")
                                .font(.headline).frame(maxWidth: .infinity).padding()
                                .foregroundStyle(.white).background(berry, in: RoundedRectangle(cornerRadius: 16))
                        }
                        NavigationLink { List {
                            LabeledContent("Schritte heute", value: band.fitness.steps(on: Date()).map { String($0) } ?? "Noch keine Daten")
                            Text("Summe der empfangenen Schrittintervalle").font(.caption)
                            LabeledContent("Letzter Puls", value: band.fitness.pulse.map { "\($0) /min" } ?? "Noch keine Daten")
                            if let at = band.fitness.pulseAt { Text(at.formatted()).font(.caption) }
                            if let start = band.fitness.sleepStart, let end = band.fitness.sleepEnd {
                                let minutes = Int(end.timeIntervalSince(start)) / 60
                                LabeledContent("Letzte Schlafperiode", value: "\(minutes / 60) Std. \(minutes % 60) Min.")
                                Text(start.formatted() + " – " + end.formatted()).font(.caption)
                            } else { LabeledContent("Letzte Schlafperiode", value: "Noch keine Daten") }
                            Text(band.healthStatus)
                            Button("Jetzt synchronisieren") { band.checkHealthService() }.disabled(!band.isReady)
                        }.navigationTitle("Meine Fitnessdaten") } label: {
                            menuRow("Meine Fitnessdaten", "figure.walk")
                        }
                        NavigationLink { List { alertsSection }.navigationTitle("Anrufhinweise") } label: {
                            menuRow("Anrufhinweise", "phone.fill")
                        }
                        NavigationLink { WhatsAppSetupView() } label: { menuRow("WhatsApp einrichten", "message.fill") }
                        if band.hasSavedBand {
                            NavigationLink { List { actionsSection }.navigationTitle("Armband") } label: {
                                menuRow("Armband", "applewatch")
                            }
                        }
                        NavigationLink { List {
                            NavigationLink("SMS-Weiterleitung") { ShortcutsHelpView() }
                            NavigationLink("Protokoll") { LogView() }
                        }.navigationTitle("Hilfe") } label: { menuRow("Hilfe", "questionmark.circle") }
                        if !band.lastResult.isEmpty { Text(band.lastResult).font(.footnote) }
                    }.padding(.horizontal, 20)
                }.padding(.bottom, 24)
            }
            .background(Color(red: 0.99, green: 0.91, blue: 0.93))
            .foregroundStyle(berry)
            .sheet(isPresented: $showingScanner) { ScannerView() }
        }
        .tint(berry)
        .preferredColorScheme(.light)
    }

    private let berry = Color(red: 0.37, green: 0.10, blue: 0.22)

    private func menuRow(_ title: String, _ symbol: String) -> some View {
        HStack {
            Label(title, systemImage: symbol)
            Spacer()
            Image(systemName: "chevron.right").font(.caption)
        }.padding().background(.white.opacity(0.75), in: RoundedRectangle(cornerRadius: 16))
    }

    private var actionsSection: some View {
        Section("Band") {
            Button("Send test notification") { band.sendTestNotification() }
                .disabled(!band.isReady)
            Button("Test call alert (rings 10 s)") { band.sendTestCall() }
                .disabled(!band.isReady)
            NavigationLink("Watch faces") { WatchFacesView() }
                .disabled(!band.isReady)
            Button("Sync time") { band.syncTime() }
                .disabled(!band.isReady)
            Button("Refresh battery") { band.requestBattery() }
                .disabled(!band.isReady)
            Button("Reconnect") { band.reconnect() }
            Button("Forget band", role: .destructive) { band.forgetBand() }
        }
    }

    private var alertsSection: some View {
        Section {
            Toggle("Zusätzliches Anruf-Popup", isOn: $extraCallPopup)
            Button("Bandvibration stärker einstellen") { band.strengthenBandVibration() }
                .disabled(!band.isReady)
            Toggle("Incoming call alerts", isOn: $callsEnabled)
                .onChange(of: callsEnabled) { _, v in CallMonitor.shared.enabled = v }
            Toggle("Missed call alerts", isOn: $missedCalls)
                .onChange(of: missedCalls) { _, v in CallMonitor.shared.notifyMissed = v }
                .disabled(!callsEnabled)
            Toggle("Keep running in background", isOn: $keepAlive)
                .onChange(of: keepAlive) { _, v in KeepAlive.shared.enabled = v }
        } header: {
            Text("Calls")
        } footer: {
            Text("iOS pauses apps in the background, so call alerts only work reliably with "
                 + "\"Keep running in background\" on. It plays inaudible silence and uses a little extra battery. "
                 + "iOS does not let apps see the caller's name.")
        }
    }

    private func batteryIcon(_ p: Int) -> String {
        switch p {
        case ..<13: return "battery.0"
        case ..<38: return "battery.25"
        case ..<63: return "battery.50"
        case ..<88: return "battery.75"
        default: return "battery.100"
        }
    }
}

struct ScannerView: View {
    @EnvironmentObject var band: BandManager
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if band.discovered.isEmpty {
                        HStack {
                            ProgressView()
                            Text("Looking for your band…").foregroundStyle(.secondary)
                        }
                    }
                    ForEach(band.discovered) { device in
                        Button {
                            band.choose(device)
                            dismiss()
                        } label: {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(device.name)
                                    Text(device.alreadyConnected ? "Connected to iPhone" : "Signal \(device.rssi) dBm")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                            }
                        }
                    }
                } footer: {
                    Text("Before connecting: in iPhone Settings → Bluetooth, tap ⓘ next to the band and "
                         + "choose \"Forget This Device\". Then reset the band (on the band: Settings → General → Reset) "
                         + "so it shows the pairing screen. If iOS asks to pair, accept.")
                }
                Section {
                    Toggle("Show all Bluetooth devices", isOn: $band.showAllDevices)
                        .onChange(of: band.showAllDevices) { _, _ in band.startScan() }
                }
            }
            .navigationTitle("Find band")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .primaryAction) { Button("Rescan") { band.startScan() } }
            }
            .onAppear { band.startScan() }
            .onDisappear { band.stopScan() }
        }
    }
}

struct WatchFacesView: View {
    @EnvironmentObject var band: BandManager

    var body: some View {
        List {
            Section {
                if band.facesLoading && band.faces.isEmpty {
                    HStack { ProgressView(); Text("Loading…").foregroundStyle(.secondary) }
                }
                ForEach(band.faces) { face in
                    Button {
                        band.selectWatchFace(face)
                    } label: {
                        HStack {
                            Image(systemName: face.current ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(face.current ? .green : .secondary)
                            Text(face.label)
                            Spacer()
                            Text("style \(face.sampler)").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .disabled(!face.selectable)
                }
            } footer: {
                Text("Only faces already on the band can be selected. Installing new faces needs a Bluetooth mode iOS apps can't use.")
            }
            if !band.lastResult.isEmpty {
                Text(band.lastResult).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Watch faces")
        .refreshable { band.loadWatchFaces() }
        .onAppear { band.loadWatchFaces() }
    }
}

struct LogView: View {
    @EnvironmentObject var log: Logbook

    var body: some View {
        List(log.lines.reversed()) { line in
            VStack(alignment: .leading, spacing: 2) {
                Text(log.format(line)).font(.caption2).foregroundStyle(.secondary)
                Text(line.text).font(.caption.monospaced()).textSelection(.enabled)
            }
        }
        .listStyle(.plain)
        .navigationTitle("Protocol log")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                ShareLink(item: log.fileURL) { Image(systemName: "square.and.arrow.up") }
                Button("Clear") { log.clear() }
            }
        }
    }
}

private struct WhatsAppSetupView: View {
    @Environment(\.openURL) private var openURL
    @State private var launchFailed = false
    private let setupText = """
    Erstelle eine persönliche Automation „WhatsApp an Fit3“. Auslöser: eine eingehende Mitteilung ausschließlich von WhatsApp. Ohne Textfilter sofort ausführen, auch bei gesperrtem iPhone. Verwende die Aktion „Send to Galaxy Fit3“ der App Fit3 Bridge. Setze App auf WhatsApp, Title auf den Titel der auslösenden Mitteilung und Message auf deren Nachrichtentext. Verwende die bei jeder Ausführung empfangene Mitteilung. Wenn die Vorschau keinen Text enthält, sende „Neue WhatsApp-Nachricht“.
    """

    var body: some View {
        List {
            if #available(iOS 27, *) {
                Section {
                    Text("Öffne Kurzbefehle mit der vorbereiteten Beschreibung. Tippe dort auf „Kurzbefehl beschreiben“, füge den Text ein und lass den Vorschlag erstellen.")
                    Button("Text kopieren und Kurzbefehle öffnen") {
                        UIPasteboard.general.setItems([["public.utf8-plain-text": setupText]], options: [.localOnly: true])
                        openURL(URL(string: "shortcuts://create-shortcut")!) { accepted in
                            launchFailed = !accepted
                        }
                    }
                    if launchFailed { Text("Öffne die App Kurzbefehle über den Home-Bildschirm. Der Text ist kopiert.") }
                }
                Section("Vorschlag bestätigen") {
                    Text("Prüfe, dass WhatsApp als Auslöser und „Send to Galaxy Fit3“ als Aktion angezeigt werden. Bestätige den Vorschlag und aktiviere die Automation, falls iOS danach fragt.")
                }
                Section("Falls „Kurzbefehl beschreiben“ fehlt") {
                    Text("Diese Funktion benötigt Apple Intelligence auf einem unterstützten iPhone.")
                    NavigationLink("Manuelle Einrichtung ansehen") { ShortcutsHelpView() }
                }
            } else {
                Text("Die automatische Weiterleitung eingehender WhatsApp-Mitteilungen benötigt iOS 27.")
            }
        }
        .navigationTitle("WhatsApp einrichten")
    }
}

struct ShortcutsHelpView: View {
    var body: some View {
        List {
            Section("SMS / iMessage → band") {
                step(1, "Open the Shortcuts app → Automation → + → Message.")
                step(2, "Leave Sender and Message Contains empty (= every message). Choose \"Run Immediately\" and turn off \"Notify When Run\". Tap Next.")
                step(3, "New Blank Automation → Add Action → search \"Send to Galaxy Fit3\".")
                step(4, "Title: tap it → Select Variable → Shortcut Input → change it to Sender.")
                step(5, "Message: Shortcut Input → Content. App: Messages. Tap Done.")
            }
            Section("WhatsApp ab iOS 27") {
                step(1, "In Kurzbefehle eine Automation für eine eingehende Mitteilung anlegen und WhatsApp auswählen.")
                step(2, "Sofort ausführen auswählen. Die Aktion Send to Galaxy Fit3 hinzufügen und als App WhatsApp auswählen.")
                step(3, "Titel und Nachricht mit dem Titel und Text der eingehenden Mitteilung befüllen. Der verfügbare Text hängt von der Mitteilungsvorschau ab.")
            }
            Section("Test it") {
                Text("Ask someone to text you, or send yourself an iMessage from another device. "
                     + "Check the Protocol log if nothing shows up.")
                    .font(.callout)
            }
        }
        .navigationTitle("Shortcuts setup")
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(n)").font(.headline).frame(width: 22)
            Text(text).font(.callout)
        }
    }
}
