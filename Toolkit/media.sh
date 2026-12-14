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
if [[ ${5:-0} == 1 && $format != WAV ]]; then opts+=(--embed-metadata --embed-thumbnail --convert-thumbnails jpg); fi
if [[ $url == https://v.redd.it/* ]]; then
 redditID=${url#https://v.redd.it/}
 redditID=${redditID%%/*}
 opts+=(--replace-in-metadata title '^DASHPlaylist$' "Reddit $redditID")
fi
exec yt-dlp --ignore-config --no-playlist --playlist-items 1 --concurrent-fragments 4 --socket-timeout 20 --no-overwrites --newline --progress --no-simulate --color never --windows-filenames --trim-filenames 170 \
 -P "$folder" -o "%(title).130B [%(id)s] $format-$quality.%(ext)s" \
 --print 'before_dl:TITLE %(title)s' --print-to-file 'after_move:filepath' "$folder/result" \
 --progress-template 'download:PROGRESS %(progress._percent_str)s %(progress._speed_str)s' \
 "${opts[@]}" -- "$url"
