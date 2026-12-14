import Darwin
import SwiftUI
import CryptoKit
import AppKit

struct ReleaseKit: Decodable {
    let build: Int
    let version, notes: String
    let files: [String:Data]
    static func read(_ url:URL) throws -> ReleaseKit {
        let info = try url.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey,.isSymbolicLinkKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true, (info.fileSize ?? Int.max) <= 32*1024*1024,
              let raw = Data(base64Encoded:releaseKey) else { throw CocoaError(.fileReadCorruptFile) }
        let key = try Curve25519.Signing.PublicKey(rawRepresentation:raw)
        let bytes = try Data(contentsOf:url)
        let body = Data(bytes.dropFirst(64))
        guard bytes.count > 64, key.isValidSignature(Data(bytes.prefix(64)),for:body) else { throw CocoaError(.fileReadCorruptFile) }
        let kit = try JSONDecoder().decode(ReleaseKit.self,from:body)
        guard kit.files.keys.allSatisfy({ $0.range(of:"^[a-zA-Z0-9][a-zA-Z0-9._-]*$",options:.regularExpression) != nil }),
              let plist = kit.files["Info.plist"],
              let fields = try PropertyListSerialization.propertyList(from:plist,format:nil) as? [String:Any],
              fields["CFBundleIdentifier"] as? String == Bundle.main.bundleIdentifier,
              fields["CFBundleVersion"] as? String == String(kit.build),
              fields["CFBundleShortVersionString"] as? String == kit.version,
              kit.files["Build.command"] != nil else { throw CocoaError(.fileReadCorruptFile) }
        return kit
    }
}

@MainActor final class Updates: ObservableObject {
    static let shared = Updates()
    let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Aureyx Toolkit Updates",isDirectory:true)
    let version = Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "?"
    let build = Int(Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") as? String ?? "") ?? 0
    @Published var available: ReleaseKit?
    @Published var busy = false
    @Published var message = "Check for a signed update on this Mac."
    @Published var automatic = !UserDefaults.standard.bool(forKey:"disableLocalUpdates") {
        didSet { UserDefaults.standard.set(!automatic,forKey:"disableLocalUpdates") }
    }
    private var timer: Timer?
    @Published private(set) var checking = false
    @Published private(set) var elapsed = 0
    @Published private(set) var verifiedStage: URL?
    private var selected: ReleaseKit?
    private var progressTimer: Timer?
    private var process: Process?
    private var cancelled = false
    var logURL: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Aureyx-Update.log") }
    func cancel() {
        guard busy, let running = process, running.isRunning else { return }
        cancelled = true
        message = "Cancelling build…"
        running.terminate()
    }
    private func observe(_ dir: URL) {
        progressTimer?.invalidate()
        let started = Date()
        elapsed = 0
        progressTimer = Timer.scheduledTimer(withTimeInterval:1,repeats:true) { _ in
            Task { @MainActor in
                guard self.busy, self.process != nil else { return }
                self.elapsed = Int(Date().timeIntervalSince(started))
                if !self.cancelled, let value = try? String(contentsOf:dir.appendingPathComponent("step"),encoding:.utf8), !value.isEmpty {
                    self.message = value.trimmingCharacters(in:.whitespacesAndNewlines)
                }
            }
        }
    }
    @Published var online = !UserDefaults.standard.bool(forKey:"disableOnline") {
        didSet { UserDefaults.standard.set(!online,forKey:"disableOnline") }
    }
    @Published var unattended = UserDefaults.standard.bool(forKey:"idleRestart") {
        didSet { UserDefaults.standard.set(unattended,forKey:"idleRestart") }
    }
    private var nextCheck = Date.distantPast
    private var pending: Int?
    private struct Latest: Decodable { let tag_name:String }
    func tick(_ model:QueueModel) {
        guard !checking, !busy else { return }
        if online, unattended, let pending, available?.build == pending,
           !NSApp.isActive, NSApp.modalWindow == nil, model.jobs.isEmpty, !model.copying,
           CGEventSource.secondsSinceLastEventType(.combinedSessionState,eventType:.keyDown) > 120, CGEventSource.secondsSinceLastEventType(.combinedSessionState,eventType:.leftMouseDown) > 120 {
            self.pending = nil
            install(model)
        } else if online && Date() >= nextCheck { fetch() }
    }
    func fetch() {
        guard !busy, !checking else { return }
        nextCheck = Date().addingTimeInterval(21600)
        checking = true
        message = "Checking GitHub Releases…"
        Task {
            defer { checking = false }
            let session = URLSession(configuration:.ephemeral)
            defer { session.finishTasksAndInvalidate() }
            do {
                let repo = "owariosu-droid/Aureyx-Toolkit"
                let api = URL(string:"https://api.github.com/repos/" + repo + "/releases/latest")!
                let (data,response) = try await session.data(from:api)
                guard (response as? HTTPURLResponse)?.statusCode == 200, data.count < 1048576 else { throw URLError(.badServerResponse) }
                let tag = try JSONDecoder().decode(Latest.self,from:data).tag_name
                guard tag.range(of:"^v[0-9]+[.][0-9]+[.][0-9]+$",options:.regularExpression) != nil else { throw URLError(.cannotParseResponse) }
                let latest = String(tag.dropFirst())
                guard latest.compare(version,options:.numeric) == .orderedDescending else {
                    message = "You have the latest public release."
                    return
                }
                message = "Downloading " + latest + "…"
                let path = "https://github.com/" + repo + "/releases/download/" + tag + "/Aureyx-Toolkit-" + latest + ".qdupdate"
                guard let url = URL(string:path) else { throw URLError(.badURL) }
                let (file,result) = try await session.download(from:url)
                defer { try? FileManager.default.removeItem(at:file) }
                guard (result as? HTTPURLResponse)?.statusCode == 200, result.url?.scheme == "https" else { throw URLError(.badServerResponse) }
                let kit = try await Task.detached(priority:.utility) { try ReleaseKit.read(file) }.value
                guard kit.version == latest, kit.build > build, kit.build >= (available?.build ?? 0) else { throw URLError(.cannotDecodeContentData) }
                selected = kit
                available = kit
                pending = kit.build
                message = "Downloaded and verified " + latest + "."
            } catch {
                message = "Online check failed. " + error.localizedDescription + " Local updates are still available."
                nextCheck = Date().addingTimeInterval(3600)
            }
        }
    }
    private var stamp: [String:Date] = [:]
    private init() {
        timer = Timer.scheduledTimer(withTimeInterval:60,repeats:true) { _ in
            Task { @MainActor in if Updates.shared.automatic { Updates.shared.check(false) } }
        }
        if automatic { check(false) }
    }
    func openFolder() {
        do {
            try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            NSWorkspace.shared.open(folder)
        } catch { message = error.localizedDescription }
    }
    func check(_ manual:Bool) {
        guard !checking, !busy else { return }
        do {
            try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            let urls = try FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:[.contentModificationDateKey],options:.skipsHiddenFiles).filter { $0.pathExtension == "qdupdate" }
            let current = Dictionary(uniqueKeysWithValues:urls.map { ($0.path,(try? $0.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate) ?? Date.distantPast) })
            if !manual && (selected != nil || current == stamp) { return }
            stamp = current
            checking = true
            let installed = build
            DispatchQueue.global(qos:.utility).async {
                let kits = urls.compactMap { try? ReleaseKit.read($0) }
                let candidate = kits.filter { $0.build > installed }.max { $0.build < $1.build }
                let invalid = urls.count - kits.count
                DispatchQueue.main.async {
                    self.checking = false
                    if let chosen = self.selected, chosen.build >= (candidate?.build ?? 0) {
                        self.available = chosen
                        self.message = "Selected file verified."
                        return
                    }
                    self.available = candidate
                    self.message = candidate != nil ? "Signature verified." : "No newer local update found."
                    if invalid > 0 { self.message += " Rejected \(invalid) invalid file(s)." }
                }
            }
        } catch { message = error.localizedDescription }
    }
    func choose() {
        guard !checking, !busy else { return }
        let p = NSOpenPanel()
        p.message = "Select a signed .qdupdate file"
        guard p.runModal() == .OK, let url = p.url else { return }
        checking = true
        message = "Verifying update signature…"
        DispatchQueue.global(qos:.userInitiated).async {
            let kit = try? ReleaseKit.read(url)
            DispatchQueue.main.async {
                self.checking = false
                guard let kit else { self.message = "Rejected invalid file. Choose a signed .qdupdate."; return }
                guard kit.build > self.build else { self.message = "This version is already installed or older."; return }
                self.pending = nil
                self.selected = kit
                self.available = kit
                self.message = "Signature verified."
            }
        }
    }
    func install(_ model:QueueModel) {
        guard let kit = available, !busy, !checking, !model.copying, model.jobs.isEmpty else { return }
        pending = nil
        let fm = FileManager.default
        let target = Bundle.main.bundleURL
        let stage = target.deletingLastPathComponent().appendingPathComponent(".quickdrop." + UUID().uuidString)
        let log = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Aureyx-Update.log")
        guard fm.isWritableFile(atPath:target.deletingLastPathComponent().path) else {
            message = "Aureyx Toolkit needs a writable location. Move the app to ~/Applications first."
            return
        }
        do {
            try fm.createDirectory(at:stage,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
            for (name,data) in kit.files { try data.write(to:stage.appendingPathComponent(name),options:.withoutOverwriting) }
            try fm.createDirectory(at:log.deletingLastPathComponent(),withIntermediateDirectories:true)
            try Data().write(to:log,options:.atomic)
            let handle = try FileHandle(forWritingTo:log)
            let p = Process()
            p.executableURL = URL(fileURLWithPath:"/bin/bash")
            p.arguments = [stage.appendingPathComponent("Build.command").path,"--stage",stage.path]
            p.standardOutput = handle
            p.standardError = handle
            busy = true
            cancelled = false
            verifiedStage = nil
            process = p
            observe(stage)
            message = "Building \(kit.version) locally. Keep Aureyx Toolkit open…"
            p.terminationHandler = { done in
                DispatchQueue.main.async {
                    self.progressTimer?.invalidate()
                    self.process = nil
                    guard !self.cancelled, done.terminationStatus == 0, !model.copying, model.jobs.isEmpty else {
                        self.busy = false
                        self.message = self.cancelled ? "Build cancelled. Your app is unchanged." : "Build stopped. Open the log for details. Your app is unchanged."
                        try? fm.removeItem(at:stage)
                        return
                    }
                    self.verifiedStage = stage
                    self.message = "Verified. Closing Aureyx Toolkit to restart…"
                    let swap = Process()
                    swap.executableURL = URL(fileURLWithPath:"/bin/bash")
                    swap.arguments = [stage.appendingPathComponent("Swap.sh").path,stage.path,String(ProcessInfo.processInfo.processIdentifier),target.path]
                    swap.standardOutput = handle
                    swap.standardError = handle
                    do {
                        try swap.run()
                        // The independent helper waits for this process before swapping bundles.
                        // No pending jobs or drive copies remain. Do not wait on a modal sheet.
                        UserDefaults.standard.synchronize()
                        Darwin.exit(EXIT_SUCCESS)
                    } catch { self.busy = false; self.message = error.localizedDescription }
                }
            }
            try p.run()
        } catch {
            progressTimer?.invalidate()
            process = nil
            busy = false
            message = error.localizedDescription
        }
    }
}

private struct ToolVersions: View {
    @State private var result = ""
    @State private var testing = false
    var body: some View {
        VStack(alignment:.leading) {
            HStack {
                Button("Read versions") {
                    testing = true
                    DispatchQueue.global(qos:.utility).async {
                        let lines = ["yt-dlp","ffmpeg","deno"].map { name -> String in
                            guard let bin = ["/opt/homebrew/bin/","/usr/local/bin/"].map({ $0 + name }).first(where:{ FileManager.default.isExecutableFile(atPath:$0) }) else { return name + " missing" }
                            let p = Process()
                            p.executableURL = URL(fileURLWithPath:bin)
                            p.arguments = name == "ffmpeg" ? ["-version"] : ["--version"]
                            let pipe = Pipe()
                            p.standardOutput = pipe
                            p.standardError = pipe
                            do { try p.run() } catch { return name + " unavailable" }
                            let data = pipe.fileHandleForReading.readDataToEndOfFile()
                            let line = String(decoding:data,as:UTF8.self).components(separatedBy:"\n").first ?? ""
                            return name + " · " + String(line.prefix(45))
                        }
                        DispatchQueue.main.async { result = lines.joined(separator:"\n"); testing = false }
                    }
                }.disabled(testing)
                Button("Backups") {
                    let u = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/QuickDrop2/Backups")
                    try? FileManager.default.createDirectory(at:u,withIntermediateDirectories:true)
                    NSWorkspace.shared.open(u)
                }
            }
            if !result.isEmpty { Text(result).font(.caption).textSelection(.enabled) }
        }
    }
}

struct UpdatePanel: View {
    @ObservedObject var updates: Updates
    @ObservedObject var model: QueueModel
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        ScrollView { VStack(alignment:.leading,spacing:12) {
            Label("Aureyx Toolkit \(updates.version)",systemImage:"arrow.down.circle").font(.title2.bold())
            Toggle("Download signed releases from GitHub every 6 hours",isOn:$updates.online)
            Toggle("Restart when idle in the background",isOn:$updates.unattended).disabled(!updates.online)
            Button("Check online now") { updates.fetch() }.disabled(updates.busy || updates.checking)
            Toggle("Check my updates folder every minute",isOn:$updates.automatic)
            Text("Save .qdupdate files in ~/Aureyx Toolkit Updates. Only signed, newer versions can be installed.").foregroundStyle(.secondary)
            HStack {
                Button("Open folder") { updates.openFolder() }
                Button("Choose file…") { updates.choose() }
                Button("Scan folder") { updates.check(true) }
            }.disabled(updates.busy || updates.checking)
            if updates.busy || updates.checking {
                HStack {
                    ProgressView().controlSize(.small)
                    if updates.busy {
                        Text("Elapsed " + String(updates.elapsed) + "s").monospacedDigit()
                        Spacer()
                        if updates.verifiedStage == nil { Button("Cancel build") { updates.cancel() } }
                    } else { Text("Checking files…") }
                }
            }
            if updates.busy { Text("Done hides this panel. The app will restart automatically after verification.").font(.caption) }
            Text(updates.message).textSelection(.enabled)
            if FileManager.default.fileExists(atPath:updates.logURL.path) {
                Button("Open update log") { NSWorkspace.shared.open(updates.logURL) }.buttonStyle(.link)
            }
            if !updates.busy, let kit = updates.available {
                Text("Version " + kit.version).font(.headline)
                Text(kit.notes)
                if model.copying { Text("Wait for the drive copy to finish.").foregroundStyle(.orange) }
                if !model.jobs.isEmpty { Text("Finish or cancel your queue first.").foregroundStyle(.orange) }
                Button("Update and restart") { updates.install(model) }.buttonStyle(.borderedProminent)
                    .disabled(updates.busy || updates.checking || model.copying || !model.jobs.isEmpty)
            }
            Divider()
            if !updates.busy {
            Text("Local tools").font(.headline)
            ForEach(["yt-dlp","ffmpeg","ffprobe","deno"],id:\.self) { name in
                let tool = ["/opt/homebrew/bin/","/usr/local/bin/"].map { $0 + name }.first { FileManager.default.isExecutableFile(atPath:$0) }
                HStack { Text(name); Spacer(); Text(tool ?? "Missing").foregroundStyle(.secondary) }
            }
            ToolVersions()
            }
            HStack { Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.cancelAction) }
        }.padding(24) }.frame(width:510,height:610)
    }
}
