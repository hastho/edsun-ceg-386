#!/bin/bash
# mkvideo.sh - turn a raw VGA2USB LR capture into an archive and a shareable video.
#
# Usage:  mkvideo.sh <capture.avi> [output_base]
#
# Produces (output_base defaults to the input name without .avi):
#   <base>_master.mkv  lossless: FFV1 video at the captured 720x400 pixels,
#                      FLAC audio untouched. Use this to check colours.
#   <base>.mp4         for sharing: 1600x1200 (4:3, square pixels), H.264
#                      yuv420p BT.709, AAC audio normalised to a -1 dB peak.
#   <base>_small.mp4   for chat uploads (Discord free: 10 MB): 800x600,
#                      lightly denoised, two-pass to a SMALL_MB size target.
#   <base>_check.png   one frame of the mp4 geometry, to check the aspect.
#
# Aspect: the card samples 720x400 with square pixels, but the CRT shows the
# frame as 4:3, so a captured pixel is 20/27 as wide as tall. Vertical is
# scaled x3 nearest-neighbour (every scanline exactly 3 lines), horizontal
# 720->1600 with Lanczos (the card already resampled that axis).
#
# Env overrides:
#   STRIP=n     paint the leftmost n pixels black (unreliable capture strip;
#               default 0, the full frame is kept)
#   CRF=n       x264 quality, lower = better/bigger (default 16)
#   SS=t T=d    only encode from time t for duration d (ffmpeg time syntax)
#   SMALL_MB=n  size target of the small mp4 in MiB (default 9.5; 0 = skip)
#   GAIN=dB     fixed audio gain instead of normalising to a -1 dB peak

set -euo pipefail

if [ $# -lt 1 ] || [ $# -gt 2 ]; then
  echo "Usage: $0 <capture.avi> [output_base]" >&2
  exit 2
fi
in=$1
base=${2:-${in%.[aA][vV][iI]}}
STRIP=${STRIP:-0}
CRF=${CRF:-16}
SMALL_MB=${SMALL_MB:-9.5}

command -v ffmpeg >/dev/null && command -v ffprobe >/dev/null ||
  { echo "ffmpeg/ffprobe not found" >&2; exit 1; }
[ -f "$in" ] || { echo "no such file: $in" >&2; exit 1; }

# optional time window, applied to every pass
range=()
[ -n "${SS:-}" ] && range+=(-ss "$SS")
[ -n "${T:-}" ]  && range+=(-t "$T")

ff() { ffmpeg -hide_banner -loglevel error -stats -y "$@"; }

info=$(ffprobe -v error -show_entries stream=codec_type,width,height,r_frame_rate \
         -of compact=p=0:nk=1 "$in")
echo "input: $in"
echo "$info" | sed 's/^/  /'
has_audio=0
grep -q '^audio' <<<"$info" && has_audio=1

# ── video filter chain for the mp4 ──
vf=""
[ "$STRIP" -gt 0 ] && vf+="drawbox=x=0:y=0:w=${STRIP}:h=ih:color=black:t=fill,"
vf+="scale=iw:ih*3:flags=neighbor,"
vf+="scale=1600:ih:flags=lanczos+accurate_rnd+full_chroma_int"
vf+=":out_color_matrix=bt709:out_range=tv,"
vf+="format=yuv420p,setsar=1"

# ── audio gain: bring the peak to -1 dBFS ──
af=()
if [ $has_audio = 1 ]; then
  if [ -z "${GAIN:-}" ]; then
    peak=$(ffmpeg -hide_banner "${range[@]}" -i "$in" -vn -af volumedetect -f null - 2>&1 |
           sed -n 's/.*max_volume: \(-\?[0-9.]*\) dB.*/\1/p')
    GAIN=$(awk -v p="${peak:-0}" 'BEGIN { g = -1 - p; if (g < 0) g = 0; printf "%.1f", g }')
    echo "audio peak ${peak:-?} dB -> gain +${GAIN} dB"
  fi
  af=(-af "volume=${GAIN}dB" -c:a aac -b:a 192k)
fi

# ── 1. lossless master ──
echo "== ${base}_master.mkv"
if [ $has_audio = 1 ]; then acodec=(-c:a flac); else acodec=(); fi
ff "${range[@]}" -i "$in" -c:v ffv1 -level 3 -g 1 -slices 4 -slicecrc 1 \
   "${acodec[@]}" "${base}_master.mkv"

# ── 2. shareable mp4 ──
echo "== ${base}.mp4"
ff "${range[@]}" -i "$in" -vf "$vf" \
   -c:v libx264 -preset slow -crf "$CRF" -tune animation \
   -colorspace bt709 -color_primaries bt709 -color_trc bt709 -color_range tv \
   "${af[@]}" -movflags +faststart "${base}.mp4"

# ── 3. small mp4 for chat uploads: 800x600, two-pass to a size target ──
if [ "$SMALL_MB" != 0 ]; then
  echo "== ${base}_small.mp4 (target ${SMALL_MB} MB)"
  sdur=$(ffprobe -v error -show_entries format=duration -of csv=p=0 "${base}.mp4")
  abr=0; [ $has_audio = 1 ] && abr=96
  # total kbit budget minus audio and ~2% container overhead
  vbr=$(awk -v mb="$SMALL_MB" -v d="$sdur" -v a="$abr" \
          'BEGIN { printf "%d", mb * 8192 * 0.98 / d - a }')
  echo "video ${vbr} kbit/s, audio ${abr} kbit/s"
  svf=""
  [ "$STRIP" -gt 0 ] && svf+="drawbox=x=0:y=0:w=${STRIP}:h=ih:color=black:t=fill,"
  svf+="hqdn3d=2:1:3:3,"
  svf+="scale=800:600:flags=lanczos+accurate_rnd+full_chroma_int"
  svf+=":out_color_matrix=bt709:out_range=tv,format=yuv420p,setsar=1"
  x264=(-c:v libx264 -preset slow -b:v "${vbr}k" -maxrate "$((vbr * 2))k"
        -bufsize "$((vbr * 4))k" -tune animation
        -colorspace bt709 -color_primaries bt709 -color_trc bt709 -color_range tv)
  plog="${base}_small_2pass"
  ff "${range[@]}" -i "$in" -vf "$svf" "${x264[@]}" -pass 1 -passlogfile "$plog" \
     -an -f mp4 /dev/null
  if [ $has_audio = 1 ]; then
    sa=(-af "volume=${GAIN}dB" -c:a aac -b:a "${abr}k")
  else
    sa=()
  fi
  ff "${range[@]}" -i "$in" -vf "$svf" "${x264[@]}" -pass 2 -passlogfile "$plog" \
     "${sa[@]}" -movflags +faststart "${base}_small.mp4"
  rm -f "${plog}"-0.log "${plog}"-0.log.mbtree
fi

# ── 4. geometry check frame (middle of the clip) ──
dur=$(ffprobe -v error -show_entries format=duration -of csv=p=0 "${base}.mp4")
mid=$(awk -v d="$dur" 'BEGIN { printf "%.2f", d / 2 }')
ff -ss "$mid" -i "${base}.mp4" -frames:v 1 -update 1 "${base}_check.png" 2>/dev/null

echo
ls -lh "$in" "${base}_master.mkv" "${base}.mp4" "${base}_check.png"
if [ "$SMALL_MB" != 0 ]; then ls -lh "${base}_small.mp4"; fi
