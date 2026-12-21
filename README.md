## Wi-Fi Transfer for iPhone, Mac and Windows

Use the same trusted private Wi-Fi network. In Library, select the music you want to share or leave the selection empty for receive-only mode. Choose Wi-Fi Transfer and confirm. The desktop needs Deno 2 (Windows Set up tools or brew install deno on Mac). Allow private network access if asked.

Scan the QR code in iPhone Camera and open Safari, or type the link into another computer's browser. Tap a track and choose Download, then find it in Files → Downloads. Send audio to computer accepts accessible audio files from Files. Received tracks appear in Library and the Wi-Fi Inbox under your chosen output folder. Duplicate names are rejected. Limits are 256 MiB per track and 1 GiB uploaded per session. Use another network address if a VPN or virtual adapter is listed first.

Keep the transfer window open until finished. Stop sharing revokes the session. Links expire after 15 minutes. Transfers use unencrypted HTTP on private IPv4 interfaces, including private VPNs. Anyone with the link and network access can send files and retrieve selected tracks. Only accept files from trusted devices. This is a Safari companion for transfers. Apple Music subscription tracks cannot be exported this way.

## Windows 10 and 11 (x64)

Download **Aureyx-Toolkit-Windows-x64.zip**, extract it and open **Aureyx Toolkit.exe**. The portable Windows build is unsigned and may trigger SmartScreen. It includes the .NET runtime.

Use **Set up tools** in the Windows 4.2.1 build to download missing tools from GitHub. SHA-256 checks run before installation. No WinGet or restart required.

- Download public media links in batches or process local files offline. Choose MP3, MP4, M4A, WAV or FLAC, trim in seconds and optionally normalize volume.
- Select tracks to copy them to your player. Removing library entries keeps files intact.
- Updates opens the release page. Windows upgrades are manual. The .qdupdate package is for Mac only.
- See the [Windows source and setup notes](https://github.com/owariosu-droid/Aureyx-Toolkit/tree/main/Windows).

Aureyx Toolkit 4.2.1 • macOS 13+ • Apple Silicon and Intel
Finish queued jobs and quit QuickDrop using Command-Q. Open Install Aureyx Toolkit inside this extracted Toolkit folder. If Finder isolates the unsigned installer, review and run Build.command from this folder. Apple Command Line Tools build and ad-hoc sign ~/Applications/Aureyx Toolkit.app locally. For media processing install yt-dlp, ffmpeg and deno via Homebrew if needed. The app runs independently of Terminal after installation.
QuickDrop 3.1–3.3 users can also select the separate signed .qdupdate file in Updates → Choose file. Use one method only. Settings and library use the existing bundle ID.

INTEGRATIONS
Paste a public Reddit video post, redd.it link, direct v.redd.it video, X/Twitter status, Instagram reel, TikTok video, Vimeo video, SoundCloud track or Twitch clip. Paste an individual video URL for posts with multiple items. Aureyx Toolkit requests only the first item by default. Some public posts still require authentication or are unavailable by region. Use the full post URL if a short link fails. Silent posts have no audio to export.

Paste a standard open.spotify.com track, album, playlist, artist, show or episode link by itself. Aureyx Toolkit requests title and artwork from Spotify. Save link creates a .webloc shortcut in your chosen folder and adds it to Library → Links. Open it for playback via Spotify. No Spotify audio is extracted. Enable automatic organization to put shortcuts in a Links subfolder.

LIBRARY ACTIONS
Remove forgets the library entry and leaves files untouched. Undo restores the last removed group before leaving Library. Select tracks and choose Copy to drive to export without replacing existing files. Wait for the count before ejecting. Offline includes missing files and disconnected drives. Refresh after reconnecting a drive or choose Reconnect file from the row menu to update a path.

LOCAL UPDATES
Online checks use GitHub Releases at launch and every six hours while the window is running. Signed updates are verified before use. Automatic restart is optional and waits for the app to be in the background with no jobs or transfers. Apple Command Line Tools are required for updates.
Signed local packages are checked in ~/Aureyx Toolkit Updates. Launch Updates to check or install a selected package. Finish queued work first. Done hides the panel while building. Leave the app running for automatic restart. Previous apps are kept in ~/Library/Application Support/QuickDrop2/Backups.

DOWNLOAD
Paste or drag public YouTube and Pinterest links. Separate batches with spaces or new lines. For whole YouTube playlists, use youtube.com/playlist?list=… . A watch link saves just the selected video. Only use playlists you intend to download in full. Private or unavailable entries may fail. Use a Pins-only batch for Image. This saves the main image or cover. No boards or login required content. Use media you have permission to save.

CONVERT
Choose audio or video files, or drop Finder files into the window. Processing is local with FFmpeg. MP4 requires a video track. MP3, WAV and M4A require audio. Existing files are preserved. Source metadata and available cover art are retained where supported. WAV and re-encoded video may not carry artwork.

OPTIONS
Enter start and end as seconds or hh:mm:ss. Blank means the beginning or end. Times apply to the batch until reset. Downloads fetch the original before cutting. Normalization targets −16 LUFS. Use automatic organization for Music, Videos and Images folders. Clipboard detection is off initially. If enabled, the window checks changed clipboard text locally and suggests supported links. YouTube previews contact YouTube after a link is accepted or pasted. macOS approval is needed for notifications.

LIBRARY
Search and filter previous downloads, conversions and files added from Finder. Play compatible files in the preview or open them in another app. Removing a library reference leaves the file on disk. For recognized media files, matching source and export settings are skipped while the recorded output exists, even if the folder changes. Detection starts with version 3 and is based on matching links or file paths and modification times, not file contents.

BACKGROUND
Open Background and choose artwork to add it to the local collection. Select any saved thumbnail to restore it. Your current artwork and dimming are retained. Artwork and copies are stored in ~/Library/Application Support/QuickDrop2.

Close the window to continue queued work. Reopen via the menu bar arrow. Quitting ends the queue. Downloads and conversions share one queue. Pause takes effect between jobs.

UPDATE RECOVERY
If the old window stays open after compilation, quit via the menu bar arrow. If the installer times out, quit the app fully and run Finish Update.command from the staged folder. Logs are in ~/Library/Logs under QuickDrop-Update.log for earlier versions, Aureyx-Update.log for 4.0 updates, or Aureyx Toolkit-Install.log for the installer.
