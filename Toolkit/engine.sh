#!/bin/bash
set -euo pipefail
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
cd "$(dirname "$0")"
sourcePath=$1; folder=$2; fmt=$3; quality=$4; mode=$5
start=$6; end=$7; normalize=$8; tags=$9
if [[ $mode == list ]]; then
 exec yt-dlp --ignore-config --yes-playlist --flat-playlist --skip-download --print 'ITEM %(id)s' -- "$sourcePath"
fi
mkdir -p "$folder"
if [[ $fmt == Image ]]; then exec /bin/bash media.sh "$sourcePath" "$folder" Image 0; fi
tmp=$(mktemp -d "$folder/.quickdrop.XXXXXXXX")
child=''
cleanup(){
 if [[ -n "$child" ]]; then kill "$child" 2>/dev/null || true; wait "$child" 2>/dev/null || true; fi
 rm -rf -- "$tmp"
}
trap cleanup EXIT
trap 'exit 130' INT TERM
run(){
 "$@" &
 child=$!
 wait "$child" || { echo "ERROR: $1 failed. Check input tracks, permissions and installed tools."; child=''; exit 1; }
 child=''
}
ext=$(printf '%s' "$fmt" | tr A-Z a-z)
suffix=''
profile=""
rate=256k
crf=20
videoAudio=192k
preset=veryfast
filter='pad=ceil(iw/2)*2:ceil(ih/2)*2'
if [[ $quality == Compact || $quality == Balanced ]]; then
 profile=$quality
 if [[ $profile == Compact ]]; then
  rate=128K; crf=28; videoAudio=96k; height=720; width=1280
 else
  rate=192K; crf=24; videoAudio=128k; height=1080; width=1920
 fi
 preset=fast
 quality=$rate
 if [[ $fmt == MP4 ]]; then
  quality=$height
  filter="scale=w='min(iw,if(gt(iw,ih),$width,$height))':h='min(ih,if(gt(iw,ih),$height,$width))':force_original_aspect_ratio=decrease:force_divisible_by=2"
 fi
fi
if [[ $mode == download ]]; then
 run /bin/bash media.sh "$sourcePath" "$tmp" "$fmt" "$quality" "$tags" "$profile"
 IFS= read -r input < "$tmp/result"
 [[ -f "$input" && "$input" == "$tmp/"* ]] || exit 1
else
 input="$sourcePath"
 [[ -f "$input" ]] || { echo 'ERROR: Source file missing'; exit 1; }
 suffix=' - converted'
fi
name=${input##*/}
base=${name%.*}
result="$input"
recode=0
if [[ -n "$profile" ]]; then
 recode=1
 if [[ $mode == download && ( $fmt == MP3 || $fmt == M4A ) ]]; then
  bits=$(ffprobe -v error -select_streams a:0 -show_entries stream=bit_rate -of default=nw=1:nk=1 "$input") || bits=''
  if [[ $bits =~ ^[0-9]+$ ]] && (( bits > 0 && bits <= ${rate%K} * 1010 )); then recode=0; fi
 fi
fi
if [[ $mode == local || $recode == 1 || -n "$end" || $start != 0 || $normalize == 1 ]]; then
 echo 'STAGE Converting locally…'
 opts=(-hide_banner -nostdin -loglevel error -n -progress pipe:1 -protocol_whitelist file,pipe -i "$input")
 if [[ $start != 0 || -n "$end" ]]; then
  opts+=(-ss "$start")
  if [[ -n "$end" ]]; then opts+=(-to "$end"); fi
  suffix="$suffix [$start-${end:-end}]"
 fi
 if [[ $normalize == 1 ]]; then opts+=(-af loudnorm=I=-16:TP=-1.5:LRA=11 -ar 48000); suffix="$suffix normalized"; fi
 if [[ $tags == 1 ]]; then opts+=(-map_metadata 0); else opts+=(-map_metadata -1); fi
 case "$fmt" in
  MP4) opts+=(-map 0:V:0 -map '0:a:0?' -c:v libx264 -preset "$preset" -crf "$crf" -vf "$filter" -pix_fmt yuv420p -c:a aac -b:a "$videoAudio" -movflags +faststart);;
  MP3|M4A|WAV)
    opts+=(-map 0:a:0)
    if [[ $fmt != WAV && $tags == 1 ]]; then
     cover=$(ffprobe -v error -protocol_whitelist file,pipe -select_streams v -show_entries stream=index:stream_disposition=attached_pic -of csv=p=0 "$input" | awk -F, '$2==1 {print $1;exit}') || cover=''
     if [[ -n "$cover" ]]; then opts+=(-map "0:$cover" -c:v mjpeg -disposition:v attached_pic); fi
    fi
    case "$fmt" in
     MP3) opts+=(-c:a libmp3lame); if [[ $quality == 0 ]]; then opts+=(-q:a 0); else opts+=(-b:a "$quality"); fi;;
     WAV) opts+=(-c:a pcm_s16le);;
     M4A) opts+=(-c:a aac -b:a "$rate");;
    esac;;
  *) exit 1;;
 esac
 result="$tmp/export.$ext"
 run ffmpeg "${opts[@]}" "$result"
 if [[ -n "$profile" && $mode == download && $start == 0 && -z "$end" && $normalize == 0 && ( $fmt == M4A || $fmt == MP3 ) && $input == *."$ext" ]]; then
  if [[ $(wc -c < "$input") -le $(wc -c < "$result") ]]; then result="$input"; fi
 fi
fi
[[ -s "$result" ]] || exit 1
if [[ $mode == download && $tags == 1 ]]; then suffix="$suffix tagged"; fi
if [[ -n "$profile" ]]; then suffix="$suffix $profile"; fi
short=$(printf '%s' "$base" | cut -c1-170)
out="$folder/$short$suffix.$ext"
i=1
while [[ -e "$out" ]]; do i=$((i+1)); out="$folder/$short$suffix ($i).$ext"; done
mv -n "$result" "$out"
[[ ! -f "$result" ]] || exit 1
printf 'FILE %s\n' "$out"
