import SwiftUI
import AVKit
import UniformTypeIdentifiers
import UserNotifications

func seconds(_ value: String) -> Double? {
    if value.isEmpty { return 0 }
    let parts = value.components(separatedBy: ":")
    guard parts.count <= 3 else { return nil }
    var sum = 0.0
    for (i,text) in parts.enumerated() {
        guard let n = Double(text), n.isFinite, n >= 0, i == 0 || n < 60,
              i == parts.count - 1 || n.rounded() == n else { return nil }
        sum = sum * 60 + n
    }
    return sum < 1_000_000_000 ? sum : nil
}
func mediaKind(_ path: String) -> String {
    let ext = (path as NSString).pathExtension.lowercased()
    if ext == "webloc" { return "Links" }
    if ["jpeg","jpg","avif","webp","png","gif","heic","tiff"].contains(ext) { return "Images" }
    if ["wav","mp3","m4a","aac","flac","ogg","opus","aiff","alac","aif","wma"].contains(ext) { return "Music" }
    return "Videos"
}
final class DeliveryDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner,.list])
    }
}
struct MediaLibrary: View {
    @ObservedObject var model: QueueModel
    let convert: (URL) -> Void
    @State private var search = ""
    @State private var kind = "All"
    @State private var player: AVPlayer?
    @State private var selected: URL?
    @State private var message = ""

    @State private var marked = Set<String>()
    @State private var removed = [String]()
    @State private var missing = Set<String>()
    @State private var alphabetical = false
    @ObservedObject private var updater = Updates.shared
    @State private var stars = Set(UserDefaults.standard.stringArray(forKey:"stars") ?? [])
    private var matches: [String] {
        let hits = model.history.filter { path in
            (kind == "All" || mediaKind(path) == kind || (kind == "Offline" && missing.contains(path)) || (kind == "Stars" && stars.contains(path))) &&
            (search.isEmpty || path.localizedCaseInsensitiveContains(search))
        }
        return alphabetical ? hits.sorted { ($0 as NSString).lastPathComponent.localizedStandardCompare(($1 as NSString).lastPathComponent) == .orderedAscending } : hits
    }
    private func removeEntries(_ paths:Set<String>) {
        if let url = selected, paths.contains(url.path) { stop() }
        removed = model.history.filter { paths.contains($0) }
        model.history.removeAll { paths.contains($0) }
        marked.subtract(paths)
        message = "Removed " + String(removed.count) + " from Library. Files unchanged."
    }
    private func reconnect(_ path:String) {
        let p = NSOpenPanel()
        p.prompt = "Reconnect"
        p.allowedContentTypes = [.audio,.movie,.image,.url]
        guard p.runModal() == .OK, let new = p.url?.path, new != path else { return }
        if selected?.path == path { stop() }
        marked.remove(path)
        if stars.remove(path) != nil { stars.insert(new) }
        model.history = [new] + model.history.filter { $0 != path && $0 != new }
        message = "Reconnected " + (new as NSString).lastPathComponent
    }
    private func copyFiles() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.prompt = "Copy here"
        guard p.runModal() == .OK, let dest = p.url else { return }
        guard !updater.busy, !model.copying else { return }
        let items = matches.filter { marked.contains($0) }
        let playlist = includePlaylist
        model.copying = true
        Task {
            let result = await Task.detached(priority:.utility) {
                var done = 0
                var tracks = [String]()
                for path in items {
                    let src = URL(fileURLWithPath:path)
                    guard (try? src.resourceValues(forKeys:[.isRegularFileKey]).isRegularFile) == true else { continue }
                    do {
                        try FileManager.default.copyItem(at:src,to:dest.appendingPathComponent(src.lastPathComponent))
                        done += 1
                        let name = src.lastPathComponent
                        if mediaKind(path) == "Music" && name.rangeOfCharacter(from:.newlines) == nil { tracks.append("./" + name) }
                    } catch { continue }
                }
                var note = ""
                if playlist && !tracks.isEmpty {
                    let title = "Aureyx-" + String(UUID().uuidString.prefix(8)) + ".m3u8"
                    do {
                        try Data((tracks.joined(separator:"\n") + "\n").utf8).write(to:dest.appendingPathComponent(title),options:.withoutOverwriting)
                        note = " Playlist: " + title
                    } catch { note = " Playlist could not be saved." }
                }
                return (done,note)
            }.value
            model.copying = false
            message = "Copied \(result.0) of \(items.count).\(result.1)"
        }
    }
    @State private var refresh = UUID()
    @AppStorage("includePlaylist") private var includePlaylist = false
    @State private var wifi = false
    private var actions: some View {
        HStack {
            Button(marked.isEmpty ? "Select all" : "Clear") { marked = marked.isEmpty ? Set(matches) : [] }
            if !marked.isEmpty {
                Toggle("M3U8",isOn:$includePlaylist).toggleStyle(.checkbox).help("Write a playlist of newly copied music in library order")
                Button(model.copying ? "Copying…" : "Copy to drive…",action:copyFiles).disabled(model.copying || updater.busy)
                Button("Remove (\(marked.count))") { removeEntries(marked) }.help("Remove from Library only")
            } else {
                Text("\(matches.count) items").foregroundStyle(.secondary)
                Button(alphabetical ? "A–Z" : "Recent") { alphabetical.toggle() }
                Button { refresh = UUID() } label: { Image(systemName:"arrow.clockwise") }.help("Refresh drive status")
            }
            Spacer()
            if !removed.isEmpty {
                Button("Undo removal") {
                    model.history = removed.filter { !model.history.contains($0) } + model.history
                    removed = []
                    message = ""
                }
            }
        }.controlSize(.small)
    }
    private func add() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.audio,.movie,.image]
        p.allowsMultipleSelection = true
        if p.runModal() == .OK {
            let paths = p.urls.map { $0.path }
            model.history = paths + model.history.filter { !paths.contains($0) }
        }
    }
    private func stop() {
        player?.pause()
        player = nil
        selected = nil
    }
    private func preview(_ url: URL) {
        stop()
        guard FileManager.default.fileExists(atPath:url.path) else {
            message = "File moved or missing. Add it again from Finder."
            return
        }
        message = ""
        if mediaKind(url.path) == "Links" { NSWorkspace.shared.open(url); return }
        selected = url
        if mediaKind(url.path) != "Images" {
            let next = AVPlayer(url:url)
            player = next
            next.play()
        }
    }
    var body: some View {
        VStack(spacing:12) {
            HStack {
                TextField("Search your library",text:$search)
                Button("Add files…",action:add)
            }
            Picker("Filter",selection:$kind) {
                ForEach(["All","Music","Videos","Images","Links","Stars","Offline"], id:\.self) { Text($0) }
            }.labelsHidden().pickerStyle(.segmented)
            actions
            Button("Wi-Fi Transfer…") { wifi = true }.disabled(model.copying || updater.busy).sheet(isPresented:$wifi) { WiFiSheet(model:model, paths:matches.filter { marked.contains($0) && mediaKind($0) == "Music" }) }
            if !message.isEmpty { Text(message).foregroundStyle(.orange) }
            if let url = selected {
                HStack {
                    Text(url.lastPathComponent).lineLimit(1)
                    Spacer()
                    Button("Close",action:stop)
                }
                if let player = player {
                    VideoPlayer(player:player).frame(height:mediaKind(url.path) == "Music" ? 95 : 190)
                    HStack {
                        Button("Play") { player.play() }
                        Button("Pause") { player.pause() }
                        Button("Restart") { player.seek(to:.zero); player.play() }
                    }
                } else if let image = NSImage(contentsOf:url) {
                    Image(nsImage:image).resizable().scaledToFit().frame(height:180)
                }
            }
            if matches.isEmpty {
                Spacer()
                Image(systemName:"rectangle.stack").font(.largeTitle)
                Text(model.history.isEmpty ? "Finished files appear here" : "No matches").font(.headline)
                Text("Add files from your Mac or change the filter.").foregroundStyle(.secondary)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing:12) {
                        ForEach(matches,id:\.self) { path in row(URL(fileURLWithPath:path)) }
                    }.padding(4)
                }
            }
        }.onDisappear { stop() }
        .onChange(of:stars) { UserDefaults.standard.set(Array($0),forKey:"stars") }
        .onChange(of:kind) { _ in marked.removeAll() }
        .onChange(of:search) { _ in marked.removeAll() }
        .onChange(of:model.history) { _ in refresh = UUID() }
        .task(id:refresh) {
            let paths = model.history
            let offline = await Task.detached(priority:.utility) {
                Set(paths.filter { !FileManager.default.fileExists(atPath:$0) })
            }.value
            if !Task.isCancelled { missing = offline }
        }
    }
    private func reveal(_ url: URL) {
        guard FileManager.default.fileExists(atPath:url.path) else {
            message = "File missing. Use Remove from Library to clear its entry."
            return
        }
        message = ""
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
    private func row(_ url: URL) -> some View {
        let category = mediaKind(url.path)
        return HStack(spacing:7) {
            Button {
                if marked.remove(url.path) == nil { marked.insert(url.path) }
            } label: { Image(systemName:marked.contains(url.path) ? "checkmark.square.fill" : "square") }.buttonStyle(.plain).help("Select")
            Button {
                if stars.remove(url.path) == nil { stars.insert(url.path) }
            } label: { Image(systemName:stars.contains(url.path) ? "star.fill" : "star") }.buttonStyle(.plain).help("Favorite")
            Button { preview(url) } label: {
                Image(systemName:category == "Links" ? "link.circle.fill" : (category == "Images" ? "photo" : "play.circle.fill")).font(.title2)
            }.buttonStyle(.plain).help("Preview")
            VStack(alignment:.leading) {
                Text(url.deletingPathExtension().lastPathComponent).lineLimit(1).truncationMode(.middle)
                Text((missing.contains(url.path) ? "Offline · " : "") + url.pathExtension.uppercased() + " · " + url.deletingLastPathComponent().lastPathComponent).lineLimit(1).font(.caption).foregroundStyle(.secondary)
            }.help(url.path)
            Spacer()
            if category != "Images" && category != "Links" {
                Button { stop(); convert(url) } label: { Image(systemName:"arrow.triangle.2.circlepath") }.help("Convert")
            }
            Button { reveal(url) } label: {
                Image(systemName:"folder").frame(width:16)
            }.help("Reveal in Finder").accessibilityLabel("Reveal in Finder")
            Button { removeEntries([url.path]) } label: {
                Label("Remove",systemImage:"minus.circle")
            }.help("Remove from Library only. Keeps the file on disk.").accessibilityLabel("Remove from Library")
            Menu {
                Button("Reconnect file…") { reconnect(url.path) }
                Button("Copy path") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(url.path,forType:.string)
                }
                Button("Open in default app") { NSWorkspace.shared.open(url) }
            } label: { Image(systemName:"ellipsis.circle") }.menuStyle(.borderlessButton).fixedSize()
        }
    }
}

import CoreImage

struct WiFiSheet: View {
    @ObservedObject var model: QueueModel
    let paths: [String]
    @AppStorage("folder") private var destination = NSHomeDirectory() + "/Downloads/Aureyx Toolkit"
    @Environment(\.dismiss) private var dismiss
    @State private var process: Process?
    @State private var pipe: Pipe?
    @State private var urls = [String]()
    @State private var index = 0
    @State private var note = "Use trusted Wi-Fi only. Anyone with this link on your network can download selected tracks and send audio. HTTP is unencrypted."
    private func qr(_ link:String) -> NSImage {
        let filter = CIFilter(name:"CIQRCodeGenerator")!
        filter.setValue(Data(link.utf8),forKey:"inputMessage")
        let image = filter.outputImage!.transformed(by:CGAffineTransform(scaleX:8,y:8))
        let cg = CIContext().createCGImage(image,from:image.extent)!
        return NSImage(cgImage:cg,size:NSSize(width:240,height:240))
    }
    private func stop() {
        try? pipe?.fileHandleForWriting.close()
        pipe = nil
        if let p = process, p.isRunning { p.terminate() }
        process = nil
        model.copying = false
        urls = []
        index = 0
    }
    private func start() {
        guard !model.copying, !Updates.shared.busy else { return }
        guard let exe = ["/opt/homebrew/bin/deno","/usr/local/bin/deno",NSHomeDirectory()+"/.deno/bin/deno"].first(where:{FileManager.default.isExecutableFile(atPath:$0)}),
              let script = Bundle.main.path(forResource:"transfer",ofType:"js") else { note="Install Deno with Homebrew and try again."; return }
        let p = Process(), input = Pipe(), output = Pipe()
        p.executableURL = URL(fileURLWithPath:exe)
        p.arguments = ["run","--no-config","--no-prompt","--allow-net","--allow-read","--allow-write","--allow-sys=networkInterfaces",script]
        p.standardInput = input
        p.standardOutput = output
        do {
            let data = try JSONSerialization.data(withJSONObject:["folder":destination,"paths":paths] as [String:Any]) + Data([10])
            try p.run()
            model.copying = true
            process=p
            pipe=input
            note="Starting…"
            try input.fileHandleForWriting.write(contentsOf:data)
            Task { @MainActor in
                do {
                    for try await line in output.fileHandleForReading.bytes.lines {
                        guard process === p else { return }
                        if line.hasPrefix("URL ") { urls.append(String(line.dropFirst(4)));note="Scan with Camera or open this link on the other device." }
                        if line.hasPrefix("ERROR ") { note=String(line.dropFirst(6)) }
                        if line.hasPrefix("FILE ") {
                            let path=String(line.dropFirst(5))
                            model.history=[path]+model.history.filter{$0 != path}
                            note="Received " + (path as NSString).lastPathComponent
                        }
                    }
                } catch { note=error.localizedDescription }
                if process === p {
                    if !urls.isEmpty { note="Session ended." }
                    else if note=="Starting…" { note="Check Deno 2 and local network permissions." }
                    stop()
                }
            }
        } catch { stop(); note=error.localizedDescription }
    }
    var body: some View {
        VStack(spacing:14) {
            Text("Wi-Fi Transfer").font(.title.bold())
            Text("15 minutes · \(paths.count) selected · Audio only")
            if urls.indices.contains(index) {
                Image(nsImage:qr(urls[index])).interpolation(.none).padding(16).background(Color.white)
                Text(urls[index]).font(.caption).textSelection(.enabled)
                if urls.count>1 { Button("Try another network"){ index=(index+1)%urls.count } }
            }
            Text(note).fixedSize(horizontal:false,vertical:true)
            Text("Receive in "+destination+"/Wi-Fi Inbox").font(.caption).foregroundStyle(.secondary)
            HStack {
                if process == nil { Button("Start sharing"){start()}.buttonStyle(.borderedProminent) }
                Button(process == nil ? "Close" : "Stop sharing"){stop();dismiss()}
            }
        }.padding(24).frame(width:460).onDisappear { if process != nil { stop() } }
    }
}
