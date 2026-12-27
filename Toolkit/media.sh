#!/bin/bash
set -eu
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
url=$1
folder=$2
format=$3
quality=$4
mkdir -p "$folder"
if [[ $url == https://pin.it/* || $url == https://www.pinterest.com/pin/* ]]; then
 helper="$(dirname "$0")/pin.js"
 if [[ $format == Image ]]; then
   exec deno run --no-prompt --allow-net=pin.it,pinterest.com,www.pinterest.com,api.pinterest.com,i.pinimg.com --allow-write="$folder" "$helper" "$url" Image "$folder"
 fi
 url=$(deno run --no-prompt --allow-net=pin.it,pinterest.com,www.pinterest.com,api.pinterest.com "$helper" "$url" "$format")
fi
if [[ $format == M4A ]]; then
 opts=(-f 'ba[ext=m4a]/ba/b' -x --audio-format m4a --audio-quality 0)
elif [[ $format == WAV ]]; then
 opts=(-f ba/b -x --audio-format wav)
elif [[ $format == MP3 ]]; then
 opts=(-f ba/b -x --audio-format mp3 --audio-quality "$quality")
else
 cap=""
 if [[ $quality != 0 ]]; then cap="[height<=$quality]"; fi
 if [[ $quality == 0 || $quality -gt 1080 ]]; then
   opts=(-f "bv${cap}+ba/b${cap}/bv${cap}" --merge-output-format mp4 --remux-video mp4)
 else
   opts=(-f "bv${cap}[vcodec^=avc1]+ba[ext=m4a]/b${cap}[ext=mp4]/bv${cap}+ba/b${cap}/bv${cap}" --merge-output-format mp4 --remux-video mp4)
 fi
fi
if [[ -n "${6:-}" && $format == MP4 ]]; then
 opts[1]="${opts[1]}/bv*+ba/b/bv"
fi
if [[ ${5:-0} == 1 && $format != WAV ]]; then opts+=(--embed-metadata --embed-thumbnail --convert-thumbnails jpg); fi
if [[ $url == https://v.redd.it/* ]]; then
 redditID=${url#https://v.redd.it/}
 redditID=${redditID%%/*}
 opts+=(--replace-in-metadata title '^DASHPlaylist$' "Reddit $redditID")
fi
args=(--ignore-config --no-playlist --playlist-items 1 --concurrent-fragments 4 --socket-timeout 20 --no-overwrites --newline --progress --no-simulate --color never --windows-filenames --trim-filenames 170 \
 -P "$folder" -o "%(title).130B [%(id)s] $format-$quality.%(ext)s" \
 --print 'before_dl:TITLE %(title)s' --print-to-file 'after_move:filepath' "$folder/result" \
 --progress-template 'download:PROGRESS %(progress._percent_str)s %(progress._speed_str)s' \
 "${opts[@]}")
if [[ $url != https://x.com/* && $url != https://twitter.com/* ]]; then
 exec yt-dlp "${args[@]}" -- "$url"
fi
log="$folder/x-error.log"
pid=''
trap 'if [[ -n "$pid" ]]; then kill "$pid" 2>/dev/null || true; fi; exit 130' INT TERM
attempt(){
 yt-dlp "${args[@]}" "$@" -- "$url" 2>"$log" &
 pid=$!
 wait "$pid"
}
missing(){
 [[ ! -s "$folder/result" ]] &&
 grep -Eiq 'Video #[0-9]+ is unavailable|Media #[0-9]+ is not a video|No video could be found|No video formats found|No downloadable video|No formats found' "$log"
}
if attempt; then exit 0; fi
if missing && [[ $url == */video/1 ]]; then
 echo "STAGE Checking full X post for first video…"
 url=${url%/video/1}
 if attempt; then exit 0; fi
fi
if missing; then
 echo "STAGE Checking public X embedded player…"
 if attempt --extractor-args twitter:api=syndication; then exit 0; fi
fi
if missing; then
 echo "ERROR: X did not return a public video. Check the video number or paste the original quoted post."
fi
cat "$log" >&2
exit 1
