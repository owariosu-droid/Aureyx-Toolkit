import UniformTypeIdentifiers
import AppKit
import SwiftUI

final class Wallpaper: ObservableObject {
    private let path = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("QuickDrop2/Wallpaper")
    @Published var image: NSImage?
    @Published var gallery: [URL] = []
    private var directory: URL { path.deletingLastPathComponent().appendingPathComponent("Art") }
    private func collect(_ data: Data) throws {
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        if gallery.contains(where:{ (try? Data(contentsOf:$0)) == data }) { return }
        let url = directory.appendingPathComponent(UUID().uuidString)
        try data.write(to:url,options:.atomic)
        gallery.append(url)
    }
    func select(_ url:URL) {
        do {
            let data = try Data(contentsOf:url)
            guard let art = NSImage(data:data), art.isValid else { throw CocoaError(.fileReadCorruptFile) }
            try save(data)
            image = art
        } catch { NSAlert(error:error).runModal() }
    }
    init() {
        gallery = (try? FileManager.default.contentsOfDirectory(at:directory,includingPropertiesForKeys:nil,options:.skipsHiddenFiles)) ?? []

        if let data = try? Data(contentsOf: path), let saved = NSImage(data: data), saved.isValid {
            image = saved
            try? collect(data)
            return
        }
        let old = "QuickDrop 2.app/Contents/Resources/Background"
        let home = FileManager.default.homeDirectoryForCurrentUser
        let candidates: [URL?] = [
            home.appendingPathComponent("Applications/QuickDrop 2.1.app/Contents/Resources/Background"),
            URL(fileURLWithPath:"/Applications/QuickDrop 2.1.app/Contents/Resources/Background"),
            home.appendingPathComponent("Applications/" + old),
            URL(fileURLWithPath: "/Applications").appendingPathComponent(old),
            Bundle.main.resourceURL?.appendingPathComponent("Background")
        ]
        for url in candidates.compactMap({ $0 }) {
            guard let data = try? Data(contentsOf: url), let art = NSImage(data: data), art.isValid else { continue }
            image = art
            do { try save(data) }
            catch { DispatchQueue.main.async { NSAlert(error: error).runModal() } }
            return
        }
    }
    private func save(_ data: Data) throws {
        try collect(data)
        try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: path, options: .atomic)
    }
    func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url)
            guard let next = NSImage(data: data), next.isValid else { throw CocoaError(.fileReadCorruptFile) }
            try save(data)
            image = next
        } catch { NSAlert(error: error).runModal() }
    }
}
struct Backdrop: View {
    let art: NSImage?
    let dim: Double
    var body: some View {
        GeometryReader { g in
            ZStack {
                LinearGradient(colors: [Color(red:0.42,green:0.02,blue:0.10),Color(red:0.09,green:0.06,blue:0.13),Color.indigo.opacity(0.56)],startPoint:.bottomLeading,endPoint:.topTrailing)
                if let art {
                    Image(nsImage: art).resizable().scaledToFill()
                        .frame(width:g.size.width,height:g.size.height,alignment:.leading).clipped()
                }
                Color.black.opacity(dim)
                LinearGradient(colors: [.clear,.black.opacity(0.62)],startPoint:.center,endPoint:.bottom)
            }
        }.ignoresSafeArea()
    }
}
