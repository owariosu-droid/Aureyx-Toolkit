import Combine
import UserNotifications
import UniformTypeIdentifiers
import SwiftUI
import AppKit

func videoID(_ raw: String) -> String? {
    var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if !text.contains("://") { text = "https://" + text }
    guard let u = URLComponents(string: text), let host = u.host?.lowercased(), u.user == nil, u.password == nil, u.port == nil, ["https","http"].contains(u.scheme?.lowercased() ?? "") else { return nil }
    let parts = u.path.split(separator: "/").map(String.init)
    if let normalized = supportedLink(host,parts) { return normalized }
    if host == "pin.it", parts.count == 1,
       parts[0].range(of: "^[A-Za-z0-9_-]+$", options: .regularExpression) != nil {
        return "https://pin.it/" + parts[0]
    }
    if host.range(of: #"^(?:[a-z0-9-]+\.)*pinterest\.(?:com|[a-z]{2}|(?:co|com)\.[a-z]{2})$"#, options: .regularExpression) != nil,
       parts.count == 2, parts[0] == "pin",
       let pin = parts[1].components(separatedBy: "--").last,
       pin.range(of: "^[0-9]{1,30}$", options: .regularExpression) != nil {
        return "https://www.pinterest.com/pin/" + pin + "/"
    }
    var id: String?
    if ["youtu.be","www.youtu.be"].contains(host) { id = parts.first }
    if ["youtube.com","www.youtube.com","m.youtube.com","music.youtube.com"].contains(host) {
        if u.path == "/playlist", let list = u.queryItems?.first(where: { $0.name == "list" })?.value,
           list.range(of: "^[a-zA-Z0-9_-]+$", options: .regularExpression) != nil {
            return "https://www.youtube.com/playlist?list=" + list
        }
        if u.path == "/watch" { id = u.queryItems?.first(where: { $0.name == "v" })?.value }
        else if parts.count == 2 && ["shorts","live","embed"].contains(parts[0]) { id = parts[1] }
    }
    guard let key = id, key.utf8.count == 11,
          key.range(of: "^[A-Za-z0-9_-]+$", options: .regularExpression) != nil else { return nil }
    return key
}
struct Job: Identifiable {
    let id = UUID()
    let key, format, quality, folder: String
    var title: String
    var start = "0", end = "", normalize = false, tags = true
    var local: Bool { key.hasPrefix("/") }
    var playlist: Bool { key.hasPrefix("https://www.youtube.com/playlist?") }
    var mode: String { local ? "local" : (playlist ? "list" : "download") }
    var signature: String {
        let modified = local ? (try? URL(fileURLWithPath:key).resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate)?.timeIntervalSince1970 : nil
        return [key,format,quality,start,end,String(normalize),String(tags),String(modified ?? 0)].joined(separator:"|")
    }
    var link: String { local ? key : key.hasPrefix("https://") ? key : "https://www.youtube.com/watch?v=" + key }
}
final class QueueModel: ObservableObject {
    @Published var copying = false
    @Published var jobs: [Job] = []
    @Published var paused = false
    @Published var failed: [Job] = []
    @Published var status = ""
    @Published var progress = 0.0
    @Published var errors: [String] = []
    @Published var history = UserDefaults.standard.stringArray(forKey: "recent") ?? [] {
        didSet { UserDefaults.standard.set(history, forKey: "recent") }
    }
    @Published var notice = ""
    private var records = UserDefaults.standard.dictionary(forKey:"outputs") as? [String:String] ?? [:]
    private var items: [String] = []
    func add(_ job: Job) {
        if jobs.contains(where: { $0.signature == job.signature }) ||
            (records[job.signature].map { FileManager.default.fileExists(atPath:$0) } ?? false) {
            notice = "Skipped a duplicate · " + job.title
            return
        }
        jobs.append(job)
    }
    var running: Bool { active != nil }
    private var active: Process?
    private var stopped = false
    private var path = ""
    private var detail = ""
    func cancel(_ job: Job) {
        if jobs.first?.id == job.id && active != nil {
            stopped = true
            status = "Cancelling…"
            if let p = active, p.isRunning { p.terminate() }
        } else { jobs.removeAll { $0.id == job.id } }
    }
    func start() {
        guard !paused, active == nil, let job = jobs.first else { return }
        stopped = false
        progress = 0
        path = ""
        detail = ""
        items = []
        status = job.playlist ? "Reading playlist…" : "Preparing…"
        let p = Process()
        let pipe = Pipe()
        active = p
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = [Bundle.main.resourceURL!.appendingPathComponent("engine.sh").path,
                       job.link, job.folder, job.format, job.quality, job.mode, job.start, job.end, job.normalize ? "1":"0", job.tags ? "1":"0"]
        p.standardOutput = pipe
        p.standardError = pipe
        do { try p.run() }
        catch { detail = error.localizedDescription; finish(false); return }
        DispatchQueue.global(qos: .utility).async {
            var buffer = Data()
            while true {
                let chunk = pipe.fileHandleForReading.availableData
                if chunk.isEmpty { break }
                buffer.append(chunk)
                while let end = buffer.firstIndex(of: 10) {
                    let line = String(decoding: buffer[..<end], as: UTF8.self)
                    buffer.removeSubrange(...end)
                    DispatchQueue.main.async { self.handle(line) }
                }
            }
            p.waitUntilExit()
            DispatchQueue.main.async { self.finish(p.terminationStatus == 0) }
        }
    }
    private func handle(_ line: String) {
        guard !stopped, !jobs.isEmpty else { return }
        if line.hasPrefix("ITEM ") {
            let id = String(line.dropFirst(5))
            if id.range(of:"^[a-zA-Z0-9_-]{11}$",options:.regularExpression) != nil { items.append(id) }
            status = "Reading playlist · " + String(items.count)
        } else if line.hasPrefix("STAGE ") { status = String(line.dropFirst(6)); progress = 0 }
        else if line.hasPrefix("out_time=") { status = "Converted " + String(line.dropFirst(9).prefix(8)) }
        else if line.hasPrefix("TITLE ") { jobs[0].title = String(line.dropFirst(6)) }
        else if line.hasPrefix("FILE ") { path = String(line.dropFirst(5)) }
        else if line.hasPrefix("PROGRESS ") {
            let value = line.dropFirst(9).trimmingCharacters(in: .whitespaces)
            progress = min(1, max(0, (Double(value.prefix { $0 != "%" }) ?? 0) / 100))
            status = progress >= 1 ? "Processing…" : value
        } else if line.contains("ERROR") && !detail.contains("ERROR") { detail = line }
        else if detail.isEmpty { detail = line }
    }
    private func finish(_ success: Bool) {
        let job = jobs.removeFirst()
        active = nil
        if !stopped {
            if job.playlist && !items.isEmpty {
                for id in items {
                    var child = Job(key:id,format:job.format,quality:job.quality,folder:job.folder,title:id)
                    child.start = job.start; child.end = job.end; child.normalize = job.normalize; child.tags = job.tags
                    add(child)
                }
                if !success { errors.append("Some playlist entries could not be read.") }
            } else if success && !path.isEmpty && FileManager.default.fileExists(atPath: path) {
                history = [path] + history.filter { $0 != path }
                records[job.signature] = path
                UserDefaults.standard.set(records,forKey:"outputs")
                if UserDefaults.standard.bool(forKey:"notify") {
                    let message = UNMutableNotificationContent()
                    message.title = job.local ? "Conversion finished" : "Download finished"
                    message.body = (path as NSString).lastPathComponent
                    UNUserNotificationCenter.current().add(UNNotificationRequest(identifier:job.id.uuidString,content:message,trigger:nil),withCompletionHandler:nil)
                }
            } else {
                failed.append(job)
                let denied = detail.localizedCaseInsensitiveContains("authentication") || detail.localizedCaseInsensitiveContains("login") || detail.contains("403")
                let reason = denied ? "The service requires sign-in or denied access. Try a public media link." : detail
                errors.append(job.title + " — " + (reason.isEmpty ? "Could not process this item" : reason))
            }
        }
        start()
    }
}

struct PreviewInfo: Decodable { let title: String }
struct StudioView: View {
    @ObservedObject var model: QueueModel
    @ObservedObject private var updates = Updates.shared
    @State private var showingUpdates = false
    @StateObject private var wall = Wallpaper()
    @AppStorage("dim") private var dim = 0.08
    @State private var editingWall = false
    @State private var tab = "Download"
    @State private var files: [URL] = []
    @State private var settings = false
    @State private var clip = ""
    @State private var lastPaste = NSPasteboard.general.changeCount
    @State private var from = ""
    @State private var until = ""
    @AppStorage("normalize") private var normalize = false
    @AppStorage("tags") private var tags = true
    @AppStorage("organize") private var organize = false
    @AppStorage("watch") private var watch = false
    @AppStorage("notify") private var notify = false
    @AppStorage("outputType") private var outputType = "MP3"
    private var converting: Bool { tab == "Convert" }
    private var spotify: Bool { !converting && keys.contains { $0.hasPrefix("https://open.spotify.com/") } }
    private var soundOnly: Bool { !converting && !keys.isEmpty && keys.allSatisfy { provider($0) == "SoundCloud" } }
    @AppStorage("soundFormat") private var soundFormat = "MP3"
    private var ready: Bool { converting ? !files.isEmpty : (valid && !spotify) }
    @State private var link = ""
    @State private var title = ""
    @State private var previewKey = ""
    @AppStorage("format") private var youtubeFormat = "MP3"
    @AppStorage("pinFormat") private var pinFormat = "Image"
    private var entries: [String] { link.split(whereSeparator: { $0.isWhitespace }).map(String.init) }
    private var keys: [String] {
        var seen = Set<String>()
        return entries.compactMap(videoID).filter { seen.insert($0).inserted }
    }
    private var valid: Bool { !entries.isEmpty && entries.allSatisfy { videoID($0) != nil } }
    private var pinterest: Bool { !keys.isEmpty && keys.allSatisfy { $0.hasPrefix("https://pin.it/") || $0.hasPrefix("https://www.pinterest.com/") } }
    private var format: String { converting ? outputType : (soundOnly ? soundFormat : (pinterest ? pinFormat : youtubeFormat)) }
    @AppStorage("audio") private var audio = "0"
    @AppStorage("video") private var video = "1080"
    @AppStorage("pinVideo") private var pinVideo = "0"
    @AppStorage("folder") private var folder = NSHomeDirectory() + "/Downloads/Aureyx Toolkit"
    private var key: String? { tab == "Download" && valid && keys.count == 1 ? keys.first : nil }
    @AppStorage("mediaSize") private var mediaSize = "Balanced"
    private var optimized: Bool { ["MP3","M4A","MP4"].contains(format) && mediaSize != "Original" }
    private var choices: [String] { format == "MP3" ? ["0","320K","192K","128K"] : ["0","2160","1440","1080","720","480","360"] }
    private func enqueue() {
        guard !updates.busy, ready else { return }
        let begin = format == "Image" ? "" : from
        let stop = format == "Image" ? "" : until
        guard let start = seconds(begin), let end = seconds(stop), stop.isEmpty || end > start else {
            model.errors.append("Enter valid times with the end after the start."); return
        }
        let quality = optimized ? mediaSize : format == "MP3" ? audio : (format == "MP4" && !converting ? (pinterest ? pinVideo : video) : "0")
        let category = format == "Image" ? "Images" : (format == "MP4" ? "Videos" : "Music")
        let destination = organize ? (folder as NSString).appendingPathComponent(category) : folder
        let sources = converting ? files.map { $0.path } : keys
        model.notice = ""
        for id in sources {
            let name = converting ? (id as NSString).lastPathComponent : (previewKey == id && !title.isEmpty ? title : id)
            var job = Job(key:id,format:format,quality:quality,folder:destination,title:name)
            job.start = start == 0 ? "0" : String(start)
            job.end = stop.isEmpty ? "" : String(end)
            job.normalize = format != "Image" && normalize
            job.tags = format != "Image" && tags
            model.add(job)
        }
        if converting { files = [] } else { link = "" }
        model.start()
    }
    private func accept(_ urls: [URL]) {
        let local = urls.filter { $0.isFileURL && !["Images","Links"].contains(mediaKind($0.path)) }
        if !local.isEmpty {
            for url in local where !files.contains(url) { files.append(url) }
            tab = "Convert"
        }
        let links = urls.filter { !$0.isFileURL }.map { $0.absoluteString }
        if !links.isEmpty { link = links.joined(separator:" "); tab = "Download" }
    }
    private func chooseFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.audio,.movie,.audiovisualContent]
        if panel.runModal() == .OK { accept(panel.urls) }
    }
    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url { folder = url.path }
    }
    var body: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 9) {
                Image(nsImage: NSImage(named: "AureyxBlack") ?? NSApplication.shared.applicationIconImage).resizable().frame(width:96,height:96)
                Text("Aureyx Toolkit").font(.system(size: 32, weight: .bold, design: .serif))
                Text("Local media studio").foregroundStyle(.white.opacity(0.85))
                Button { showingUpdates = true } label: { Label(updates.busy ? "Updating…" : (updates.available == nil ? "Updates" : "Update available"),systemImage:"arrow.down.circle") }
                    .sheet(isPresented:$showingUpdates) { UpdatePanel(updates:updates,model:model) }
                Button { editingWall.toggle() } label: { Label("Background", systemImage: "photo") }
                    .popover(isPresented: $editingWall) {
                        VStack(alignment: .leading) {
                            ScrollView(.horizontal) {
                                HStack {
                                    ForEach(wall.gallery,id:\.self) { url in
                                        if let data = try? Data(contentsOf:url), let art = NSImage(data:data) {
                                            Button { wall.select(url) } label: {
                                                Image(nsImage:art).resizable().scaledToFill().frame(width:84,height:58).clipped().cornerRadius(8)
                                            }.buttonStyle(.plain)
                                        }
                                    }
                                }
                            }.frame(height:70)
                            Button("Choose artwork…") { wall.choose() }
                            Slider(value: $dim, in: 0...0.8) { Text("Dim") }
                        }.padding().frame(width: 260)
                    }
            }.shadow(radius: 5).padding(14)
            Spacer()
            panel.frame(width: tab == "Library" ? 580 : 500)
        }.padding(22)
        .frame(minWidth: 930, idealWidth: 1120, maxWidth: .infinity, minHeight: 690, idealHeight: 760, maxHeight: .infinity)
        .dropDestination(for: URL.self) { urls, _ in accept(urls); return !urls.isEmpty }
        .onReceive(Timer.publish(every:1,on:.main,in:.common).autoconnect()) { _ in
            let pb = NSPasteboard.general
            guard watch, pb.changeCount != lastPaste else { return }
            lastPaste = pb.changeCount
            let value = pb.string(forType:.string) ?? ""
            clip = videoID(value) == nil ? "" : value
        }
        .onAppear { updates.tick(model) }
        .onReceive(Timer.publish(every:30,on:.main,in:.common).autoconnect()) { _ in updates.tick(model) }
        .background(Backdrop(art: wall.image, dim: dim))
        .preferredColorScheme(.dark)
        .tint(Color(red: 0.94, green: 0.22, blue: 0.34))
    }
    private var panel: some View {
        VStack(alignment: .leading, spacing: 16) {
            Picker("Workspace",selection:$tab) {
                ForEach(["Download","Convert","Library"],id: \.self) { Text($0) }
            }.labelsHidden().pickerStyle(.segmented).controlSize(.large)
            if tab == "Library" {
                MediaLibrary(model:model) { url in accept([url]) }
            } else {
                HStack {
                    Text(converting ? "Convert files" : "New download").font(.title2.bold())
                    Spacer()
                    Button { settings.toggle() } label: { Label("Options",systemImage:"slider.horizontal.3") }
                        .popover(isPresented:$settings) { options }
                }
                if converting {
                    Button(action:chooseFiles) {
                        Label(files.isEmpty ? "Choose files or drop them here" : "Add more files",systemImage:"plus.circle")
                            .frame(maxWidth:.infinity).padding(10)
                    }
                    if !files.isEmpty {
                        HStack {
                            Text(String(files.count) + " selected · " + (files.first?.lastPathComponent ?? "")).lineLimit(1)
                            Spacer()
                            Button("Clear") { files = [] }
                        }
                    }
                } else { downloadInput }
                if !spotify && format != "Image" && (!from.isEmpty || !until.isEmpty || normalize) {
                    Text((from.isEmpty ? "0" : from) + " → " + (until.isEmpty ? "End" : until) + (normalize ? " · Normalized" : "")).font(.caption)
                }
                if !spotify { controls }
                Divider()
                activity
            }
        }
        .padding(24).frame(maxHeight: .infinity)
        .background(Color(red: 0.08,green: 0.065,blue: 0.13).opacity(0.90), in: RoundedRectangle(cornerRadius: 24))
        .overlay(RoundedRectangle(cornerRadius: 24).stroke(.white.opacity(0.2)))
        .animation(.easeOut(duration: 0.18), value: key)
        .task(id: key) {
            guard let id = key, !id.hasPrefix("https://") else { return }
            let url = URL(string: "https://www.youtube.com/oembed?format=json&url=https%3A%2F%2Fwww.youtube.com%2Fwatch%3Fv%3D" + id)!
            var result = "Preview unavailable · " + id
            do {
                try await Task.sleep(nanoseconds: 300_000_000)
                let (data, _) = try await URLSession.shared.data(from: url)
                result = try JSONDecoder().decode(PreviewInfo.self, from: data).title
            } catch {}
            if !Task.isCancelled { title = result; previewKey = id }
        }
    }
    @ViewBuilder private var downloadInput: some View {
        if watch && !clip.isEmpty && link.isEmpty {
            Button("Use copied link") { link = clip; clip = "" }
        }
            HStack {
                Image(systemName: "link").foregroundStyle(.secondary)
                TextField("Paste one or more links", text: $link).textFieldStyle(.plain).onSubmit { enqueue() }
                if !link.isEmpty { Button("Clear") { link = "" }.buttonStyle(.plain) }
                Button("Paste") { link = NSPasteboard.general.string(forType: .string) ?? "" }
            }.padding(10).background(.background, in: RoundedRectangle(cornerRadius: 10))
            if !valid && !link.isEmpty {
                Text("Use a supported public post, clip or music link. Separate links with spaces.").foregroundStyle(.orange)
            } else if spotify, let source = key {
                SpotifyCard(link:source,model:model,folder:organize ? (folder as NSString).appendingPathComponent("Links") : folder).id(source)
            } else if spotify {
                Text("Paste Spotify links individually to save them to your library.").foregroundStyle(.orange)
            } else if keys.count > 1 {
                Text(String(keys.count) + " unique links · One format for all").foregroundStyle(.secondary)
            } else if key?.contains("/playlist?") == true { Text("YouTube playlist · All public entries") } else if pinterest {
                Label(format == "Image" ? "Pinterest · Save the main image" : "Pinterest · Video Pin required", systemImage: "pin.fill")
                    .foregroundStyle(.secondary)
            } else if let source = key, source.hasPrefix("https://") {
                Label(provider(source) + (soundOnly ? " · Audio track" : " · Public media"),systemImage:"link.circle.fill")
            } else if link.isEmpty {
                Text("YouTube · Pinterest · Reddit · X · TikTok · Instagram · Vimeo · SoundCloud · Twitch clips · Spotify links").font(.caption).foregroundStyle(.secondary)
            } else if let id = key {
                HStack(spacing: 12) {
                    AsyncImage(url: URL(string: "https://i.ytimg.com/vi/" + id + "/mqdefault.jpg")) { image in
                        image.resizable().scaledToFill()
                    } placeholder: { Color.secondary.opacity(0.12) }
                    .frame(width: 112,height: 63).clipShape(RoundedRectangle(cornerRadius: 8))
                    Text(previewKey == id ? title : "Loading preview…").font(.headline).lineLimit(3)
                }
            }
    }
    @ViewBuilder private var controls: some View {
            HStack {
                Picker("Format", selection: converting ? $outputType : (soundOnly ? $soundFormat : (pinterest ? $pinFormat : $youtubeFormat))) {
                    if pinterest && !converting { Text("Image").tag("Image") }
                    Text("MP3").tag("MP3")
                    Text("M4A").tag("M4A")
                    Text("WAV").tag("WAV")
                    if !soundOnly { Text("MP4").tag("MP4") }
                }.frame(width: 165)
                Spacer()
                if optimized {
                    Text(format == "MP4" ? (mediaSize == "Compact" ? "Up to 720p · H.264" : "Up to 1080p · H.264") : (mediaSize == "Compact" ? "128 kbps · ~1 MB/min" : "192 kbps · ~1.4 MB/min")).font(.caption)
                } else if converting && format == "MP4" { Text("H.264 · AAC") } else if format != "MP3" && format != "MP4" { Text(format == "WAV" ? "Uncompressed PCM" : "Best available").foregroundStyle(.secondary) }
                else {
                Picker("Quality", selection: format == "MP3" ? $audio : (pinterest ? $pinVideo : $video)) {
                    ForEach(choices, id: \.self) { q in
                        Text(q == "0" ? "Best available" : (format == "MP3" ? String(q.dropLast()) + " kbps" : "Up to " + q + "p")).tag(q)
                    }
                }.frame(width: 212)
                }
            }
            if ["MP3","M4A","MP4"].contains(format) {
                Picker("File size",selection:$mediaSize) {
                    Text("Compact").tag("Compact")
                    Text("Balanced").tag("Balanced")
                    Text("Original settings").tag("Original")
                }.pickerStyle(.segmented)
            }
            HStack {
                Image(systemName: "folder").foregroundStyle(.secondary)
                Text(folder.replacingOccurrences(of: NSHomeDirectory(), with: "~")).lineLimit(1).truncationMode(.middle).help(folder)
                Spacer()
                Button("Change…") { choose() }
            }
            Button(action: enqueue) {
                Label(model.jobs.isEmpty ? (converting ? "Convert to " : "Download ") + format : "Add to queue", systemImage: "arrow.down.to.line")
                    .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 5)
            }.buttonStyle(.borderedProminent).controlSize(.large).disabled(!ready || updates.busy)
    }
    private var options: some View {
        VStack(alignment:.leading,spacing:12) {
            Text("Trim · seconds or hh:mm:ss").font(.headline)
            HStack {
                TextField("Start",text:$from)
                TextField("End",text:$until)
                Button("Reset") { from = ""; until = "" }
            }
            Text("Applies to each file until reset.").font(.caption)
            Toggle("Normalize audio to −16 LUFS",isOn:$normalize)
            Toggle("Include tags and available artwork",isOn:$tags)
            Toggle("Sort into Music, Videos and Images",isOn:$organize)
            Toggle("Suggest clipboard links",isOn:$watch)
            Toggle("Notify when files finish",isOn:$notify).onChange(of:notify) { value in
                if value {
                    UNUserNotificationCenter.current().requestAuthorization(options:[.alert,.sound]) { ok,_ in
                        if !ok { DispatchQueue.main.async { notify = false; model.notice = "Enable notifications in System Settings." } }
                    }
                }
            }
            Button("Done") { settings = false }
        }.padding(20).frame(width:340)
    }
    private var activity: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if !model.jobs.isEmpty || model.paused {
                    Button(model.paused ? "Resume queue" : "Pause after current file") {
                        model.paused.toggle()
                        model.start()
                    }
                }
                if !model.failed.isEmpty {
                    Button("Retry failed jobs") {
                        guard !updates.busy else { return }
                        model.jobs.append(contentsOf: model.failed)
                        model.failed = []
                        model.errors = []
                        model.start()
                    }
                }
                ForEach(model.jobs) { job in
                    VStack(alignment: .leading) {
                        HStack {
                            Text(job.format).font(.caption.bold()).foregroundStyle(Color.pink)
                            Text(job.title).lineLimit(1)
                            Spacer()
                            Button("Cancel") { model.cancel(job) }
                        }
                        if model.running && model.jobs.first?.id == job.id {
                            if model.progress == 0 { ProgressView().controlSize(.small) } else { ProgressView(value: model.progress) }
                            Text(model.status).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                }
                if let error = model.errors.first {
                    Text(error).foregroundStyle(.red).textSelection(.enabled)
                    Button("Dismiss") { model.errors.removeFirst() }
                }
                if !model.notice.isEmpty { Text(model.notice).foregroundStyle(.secondary).lineLimit(2) }
                Button("Library · " + String(model.history.count) + " files") { tab = "Library" }.buttonStyle(.link)
                ForEach(Array(model.history.prefix(3)),id: \.self) { path in
                    Button((path as NSString).lastPathComponent) { NSWorkspace.shared.open(URL(fileURLWithPath:path)) }.lineLimit(1).buttonStyle(.plain)
                }
            }.padding(4)
        }
    }
}
@main
struct Studio: App {
    @NSApplicationDelegateAdaptor(DeliveryDelegate.self) private var delegate
    @StateObject private var model = QueueModel()
    @Environment(\.openWindow) private var openWindow
    var body: some Scene {
        Window("Aureyx Toolkit", id: "studio") { StudioView(model: model) }
            .windowStyle(.hiddenTitleBar)
        MenuBarExtra("Aureyx Toolkit", systemImage: "arrow.down.circle") {
            Text(model.jobs.isEmpty ? "Queue empty" : String(model.jobs.count) + " queued · " + model.status)
            Button("Show Aureyx Toolkit") {
                openWindow(id: "studio")
                NSApp.activate(ignoringOtherApps: true)
            }
            Button("Quit Aureyx Toolkit") {
                if !model.jobs.isEmpty {
                    let alert = NSAlert()
                    alert.messageText = "Cancel queued work and quit?"
                    alert.addButton(withTitle: "Keep working")
                    alert.addButton(withTitle: "Quit")
                    if alert.runModal() != .alertSecondButtonReturn { return }
                    if let first = model.jobs.first { model.cancel(first) }
                }
                NSApp.terminate(nil)
            }
        }
    }
}
