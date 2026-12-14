import SwiftUI
import AppKit

func supportedLink(_ host: String, _ parts: [String]) -> String? {
    let path = parts.joined(separator: "/")
    func matches(_ rule: String) -> Bool {
        path.range(of:"^(?:" + rule + ")$",options:.regularExpression) != nil
    }
    switch host {
    case "x.com","twitter.com","www.twitter.com","www.x.com","mobile.twitter.com","mobile.x.com","m.twitter.com":
        if matches(#"(?:i/web|[A-Za-z0-9_]+)/status/[0-9]+(?:/video/[1-9][0-9]*)?"#),
           let marker = parts.lastIndex(of:"status") {
            return "https://x.com/i/status/" + parts[(marker+1)...].joined(separator:"/")
        }
    case "www.reddit.com","reddit.com","old.reddit.com","new.reddit.com","m.reddit.com":
        if matches(#"(?:(?:r|user)/[A-Za-z0-9_-]+/)?comments/[A-Za-z0-9]+(?:/.*)?"#) {
            let i = parts[0] == "comments" ? 1 : 3
            return "https://www.reddit.com/comments/" + parts[i].lowercased() + "/"
        }
        if matches(#"(?:r/[A-Za-z0-9_-]+/)?s/[A-Za-z0-9_-]+"#) { return "https://www.reddit.com/" + path }
    case "redd.it":
        if matches("[A-Za-z0-9]+") { return "https://www.reddit.com/comments/" + path.lowercased() + "/" }
    case "v.redd.it":
        if matches(#"[A-Za-z0-9]+(?:/DASHPlaylist\.mpd)?"#) { return "https://v.redd.it/" + parts[0] + "/DASHPlaylist.mpd" }
    case "open.spotify.com":
        if matches(#"(?:intl-[a-zA-Z-]+/)?(?:track|album|episode|playlist|show|artist)/[A-Za-z0-9]{22}"#) {
            return "https://open.spotify.com/" + parts.suffix(2).joined(separator:"/")
        }
    case "instagram.com","www.instagram.com","m.instagram.com":
        if matches("(?:p|reel|reels|tv)/[a-zA-Z0-9_-]+") {
            return "https://www.instagram.com/" + (parts[0] == "reels" ? "reel" : parts[0]) + "/" + parts[1] + "/"
        }
    case "tiktok.com","www.tiktok.com","m.tiktok.com":
        if matches("@[A-Za-z0-9._-]+/video/[0-9]+|t/[A-Za-z0-9_-]+") { return "https://www.tiktok.com/" + path }
    case "vm.tiktok.com","vt.tiktok.com":
        if matches("[a-zA-Z0-9_-]+") { return "https://" + host + "/" + path + "/" }
    case "vimeo.com","www.vimeo.com","player.vimeo.com":
        if matches("(?:video/)?[0-9]+"), let id = parts.last { return "https://vimeo.com/" + id }
    case "soundcloud.com","www.soundcloud.com","m.soundcloud.com":
        if matches("[a-zA-Z0-9_-]+/[a-zA-Z0-9_-]+") { return "https://soundcloud.com/" + path }
    case "on.soundcloud.com":
        if matches("[A-Za-z0-9_-]+") { return "https://on.soundcloud.com/" + path }
    case "clips.twitch.tv","www.twitch.tv","twitch.tv":
        if matches("(?:[A-Za-z0-9_]+/clip/)?[A-Za-z0-9_-]+"), let slug = parts.last,
           host == "clips.twitch.tv" || parts.count == 3 { return "https://clips.twitch.tv/" + slug }
    default: break
    }
    return nil
}

func provider(_ link: String) -> String {
    switch URL(string:link)?.host {
    case "www.reddit.com","v.redd.it": return "Reddit"
    case "x.com": return "X / Twitter"
    case "www.instagram.com": return "Instagram"
    case "www.tiktok.com","vm.tiktok.com","vt.tiktok.com": return "TikTok"
    case "vimeo.com": return "Vimeo"
    case "soundcloud.com","on.soundcloud.com": return "SoundCloud"
    case "clips.twitch.tv": return "Twitch"
    case "open.spotify.com": return "Spotify"
    default: return "Media"
    }
}
struct SpotifyInfo: Decodable {
    let title: String
    let thumbnail_url: String?
}
struct SpotifyCard: View {
    let link: String
    @ObservedObject var model: QueueModel
    let folder: String
    @State private var preview: SpotifyInfo?
    @State private var status = ""
    @State private var loading = true
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                AsyncImage(url:URL(string:preview?.thumbnail_url ?? "")) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Image(systemName:"music.note").font(.title).foregroundStyle(.green)
                }.frame(width:62,height:62).clipped().cornerRadius(9)
                VStack(alignment:.leading) {
                    Text("Spotify").foregroundStyle(.green)
                    Text(preview?.title ?? (loading ? "Loading…" : "Spotify link")).lineLimit(2)
                }
            }
            Text("Save a shortcut to your library. Playback opens in Spotify.").foregroundStyle(.secondary)
            HStack {
                Button("Open in Spotify") { if let u = URL(string:link) { NSWorkspace.shared.open(u) } }
                Button("Save link",action:save).buttonStyle(.borderedProminent)
            }
            if !status.isEmpty { Text(status).font(.caption) }
        }.task(id:link) {
            var query = URLComponents(string:"https://open.spotify.com/oembed")
            query?.queryItems = [URLQueryItem(name:"url",value:link)]
            guard let u = query?.url else { return }
            do {
                let (data,_) = try await URLSession.shared.data(from:u)
                preview = try JSONDecoder().decode(SpotifyInfo.self,from:data)
            } catch {}
            loading = false
        }
    }
    private func save() {
        guard let u = URL(string:link) else { return }
        let directory = URL(fileURLWithPath:folder,isDirectory:true)
        let suffix = " [" + u.lastPathComponent + "].webloc"
        let clean = (preview?.title ?? "Spotify " + u.deletingLastPathComponent().lastPathComponent)
            .components(separatedBy:CharacterSet(charactersIn:"/:").union(.controlCharacters)).joined(separator:" ")
        let file = directory.appendingPathComponent("Spotify - " + String(clean.prefix(40)) + suffix)
        do {
            try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
            if let match = model.history.first(where:{ $0.hasSuffix(suffix) && FileManager.default.fileExists(atPath:$0) }) {
                status = "Already saved · " + (match as NSString).lastPathComponent
                return
            }
            let data = try PropertyListSerialization.data(fromPropertyList:["URL":link],format:.xml,options:0)
            try data.write(to:file,options:.withoutOverwriting)
            model.history = [file.path] + model.history.filter { $0 != file.path }
            status = "Saved in Library → Links"
        } catch { status = error.localizedDescription }
    }
}
