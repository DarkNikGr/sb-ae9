#!/usr/bin/env bash
# Keep the AE-9's DSP speaker layout ("Surround Channel Config") and the
# PipeWire card profile in sync.  They live in different layers: the mixer
# control is handled by the codec driver, while the profile (analog-stereo,
# analog-surround-51, ...) is created by the desktop's ALSA profile set.
# Changing either one updates the other, so the user only has to pick the
# layout once.
#
# The profile is treated as the master at startup: the desktop restores the
# last selected profile, and the mixer control follows it.  After that, a
# change on either side is propagated.
#
# It also mirrors the output volume across the Headphones/Line Out routes:
# WirePlumber stores a separate level per route, and switching ports would
# otherwise change the loudness.
set -u

CARD=${AE9_CARD:-Creative}
# Short wait while something is settling, or without event support.
INTERVAL=${AE9_SYNC_INTERVAL:-2}
# Longest wait without any change; only a safety net for a missed event.
IDLE=${AE9_SYNC_IDLE:-60}

log() { printf '%s ae9-profile-sync: %s\n' "$(date '+%H:%M:%S')" "$*"; }

card_num() {
	awk -v id="[$CARD" 'index($0, id) { gsub(/[^0-9]/, "", $1); print $1; exit }' \
		/proc/asound/cards 2>/dev/null
}

get_cfg() {
	amixer -c "$CARD" sget 'Surround Channel Config' 2>/dev/null |
		sed -n "s/.*Item0: '\(.*\)'/\1/p" | head -1
}

# Search for the AE-9 PipeWire device and print "<id>|<active profile>".
dev_active() {
	pw-dump 2>/dev/null | python3 -c '
import json, sys
try:
    data = json.load(sys.stdin)
except Exception:
    sys.exit(0)
for o in data:
    p = (o.get("info") or {}).get("props") or {}
    if p.get("media.class") != "Audio/Device":
        continue
    if p.get("device.vendor.id") != "0x1102" or p.get("device.product.id") != "0x0010":
        continue
    params = (o.get("info") or {}).get("params") or {}
    active = ""
    for e in params.get("Profile") or []:
        active = e.get("name", "")
    print(str(o["id"]) + "|" + active)
    break
'
}

# Print the index for the profile whose name contains $1.  Prefer the variant
# that keeps the analog microphone input.
profile_index() {
	pw-dump 2>/dev/null | python3 -c '
import json, sys
needle = sys.argv[1]
try:
    data = json.load(sys.stdin)
except Exception:
    sys.exit(1)
for o in data:
    p = (o.get("info") or {}).get("props") or {}
    if p.get("media.class") != "Audio/Device":
        continue
    if p.get("device.vendor.id") != "0x1102" or p.get("device.product.id") != "0x0010":
        continue
    profs = [e for e in ((o.get("info") or {}).get("params") or {}).get("EnumProfile") or []
             if needle in (e.get("name") or "")]
    for e in profs:
        if "input:analog-stereo" in e.get("name", ""):
            print(e["index"]); sys.exit(0)
    if profs:
        print(profs[0]["index"])
    break
' "$1"
}

profile_for_cfg() {
	case "$1" in
		2.0)  echo "analog-stereo"
		      ;;
		2.1)  echo "analog-surround-21"
		      ;;
		4.0)  echo "analog-surround-40"
		      ;;
		4.1)  echo "analog-surround-41"
		      ;;
		5.1)  echo "analog-surround-51"
		      ;;
		*)    echo "" ;;
	esac
}

cfg_for_profile() {
	case "$1" in
		*surround-51*) echo "5.1" ;;
		*surround-41*) echo "4.1" ;;
		*surround-40*) echo "4.0" ;;
		*surround-21*) echo "2.1" ;;
		*analog-stereo*) echo "2.0" ;;
		*) echo "" ;;
	esac
}

set_profile() { # dev profile-key
	local idx
	idx=$(profile_index "$2")
	[ -n "$idx" ] || return 1
	wpctl set-profile "$1" "$idx" 2>/dev/null || return 1
	log "profile -> $2 (index $idx)"
	# Let ACP create the new sink, then make it the default.
	sleep 1
	set_default_sink
}

set_default_sink() {
	local line id name
	line=$(pw-dump 2>/dev/null | python3 -c '
import json, sys
try:
    data = json.load(sys.stdin)
except Exception:
    sys.exit(1)
for o in data:
    p = (o.get("info") or {}).get("props") or {}
    if p.get("media.class") != "Audio/Sink":
        continue
    n = p.get("node.name", "")
    if "pci-0000_29_00.0" not in n or "analog" not in n or "iec958" in n:
        continue
    print(str(o["id"]) + "|" + n)
    break
')
	[ -n "$line" ] || return 0
	id=${line%%|*}
	name=${line#*|}
	wpctl set-default "$id" 2>/dev/null || true
	pw-metadata -n default 0 default.audio.sink "{\"name\":\"$name\"}" >/dev/null 2>&1 || true
	log "default sink -> $name"
}

set_cfg() {
	amixer -c "$CARD" sset 'Surround Channel Config' "$1" >/dev/null 2>&1 || return 1
	log "mixer -> $1"
}

get_out() {
	amixer -c "$CARD" sget 'AE-9 Output' 2>/dev/null |
		sed -n "s/.*Item0: '\(.*\)'/\1/p" | head -1
}

set_out() {
	amixer -c "$CARD" sset 'AE-9 Output' "$1" >/dev/null 2>&1 || return 1
	log "output -> $1"
}

# The analog sink node; wpctl set-route operates on the node, not the card.
sink_node() {
	pw-dump 2>/dev/null | python3 -c '
import json, sys
try:
    data = json.load(sys.stdin)
except Exception:
    sys.exit(1)
for o in data:
    p = (o.get("info") or {}).get("props") or {}
    if p.get("media.class") != "Audio/Sink":
        continue
    n = p.get("node.name", "")
    if "pci-0000_29_00.0" not in n or "analog" not in n or "iec958" in n:
        continue
    print(o["id"]); break
'
}

# Route index currently assigned to the analog output of the device.
route_current() { # dev
	wpctl get-route "$1" 2>/dev/null |
		sed -n '/Audio\/Sink, node/{n;s/.*route \([0-9]*\).*/\1/p;q;}'
}

route_name() { # dev index
	pw-dump 2>/dev/null | python3 -c '
import json, sys
idx = int(sys.argv[1])
try:
    data = json.load(sys.stdin)
except Exception:
    sys.exit(1)
for o in data:
    p = (o.get("info") or {}).get("props") or {}
    if p.get("media.class") != "Audio/Device":
        continue
    if p.get("device.product.id") != "0x0010":
        continue
    for e in ((o.get("info") or {}).get("params") or {}).get("EnumRoute") or []:
        if e.get("index") == idx:
            print(e.get("name", "")); sys.exit(0)
    break
' "$2"
}

route_index() { # name
	pw-dump 2>/dev/null | python3 -c '
import json, sys
name = sys.argv[1]
try:
    data = json.load(sys.stdin)
except Exception:
    sys.exit(1)
for o in data:
    p = (o.get("info") or {}).get("props") or {}
    if p.get("media.class") != "Audio/Device":
        continue
    if p.get("device.product.id") != "0x0010":
        continue
    for e in ((o.get("info") or {}).get("params") or {}).get("EnumRoute") or []:
        if e.get("name") == name:
            print(e["index"]); sys.exit(0)
    break
' "$1"
}

set_route() { # index
	local s
	s=$(sink_node)
	[ -n "$s" ] || return 1
	wpctl set-route "$s" "$1" 2>/dev/null || return 1
	log "route -> $1"
}

# WirePlumber remembers one volume per route, so switching between the
# Headphones and Line Out ports changes the level.  The user expects one
# volume for the card, so mirror it across the switch.
get_volume() { # sink
	wpctl get-volume "$1" 2>/dev/null |
		sed -n 's/^Volume: \([0-9.]*\).*/\1/p'
}

is_muted() { # sink
	wpctl get-volume "$1" 2>/dev/null | grep -q MUTED && echo 1 || echo 0
}

set_volume() { # sink value muted
	[ -n "$1" ] && [ -n "$2" ] || return 0
	wpctl set-volume "$1" "$2" 2>/dev/null || true
	wpctl set-mute "$1" "${3:-0}" 2>/dev/null || true
}

route_for_out() {
	case "$1" in
		Headphone) route_index analog-output-headphones ;;
		Speakers)
			local idx
			idx=$(route_index analog-output-lineout)
			[ -n "$idx" ] || idx=$(route_index analog-output-speaker)
			echo "$idx"
			;;
	esac
}

# Print a line for every change on the card's mixer or on a PipeWire card, sink
# or default device.  Both monitors are restarted if the card or PipeWire goes
# away; the extra line makes the main loop look again after a reconnect.
watch_events() {
	while :; do
		stdbuf -oL alsactl monitor "hw:$CARD" 2>/dev/null
		sleep 5
		echo restart
	done &
	while :; do
		LC_ALL=C stdbuf -oL pactl subscribe 2>/dev/null |
			grep --line-buffered -E 'on (card|sink|server) #'
		sleep 5
		echo restart
	done &
	wait
}

events=0
if command -v alsactl >/dev/null && command -v pactl >/dev/null &&
   command -v stdbuf >/dev/null; then
	exec 3< <(watch_events)
	events=1
else
	log "alsactl, pactl or stdbuf missing; polling every ${INTERVAL}s"
fi

# Sleep until something changed.  $1 = longest wait in seconds.
wait_change() {
	local end
	if [ "$events" = 0 ]; then
		sleep "$INTERVAL"
		return
	fi
	read -r -t "$1" -u 3 _ || return 0
	# One change causes a burst of events: let it settle, then drop the rest.
	# Events that arrive later stay queued for the next round.
	sleep 0.5
	end=$((SECONDS + 2))
	while [ "$SECONDS" -lt "$end" ] && read -r -t 0.01 -u 3 _; do :; done
}

# Wait for the card and for PipeWire to publish the AE-9.
for _ in $(seq 1 60); do
	[ -n "$(card_num)" ] && [ -n "$(dev_active)" ] && break
	sleep 1
done

last_cfg=""
last_prof=""
last_out=""
last_route=""
last_vol=""
last_mute=0
first=1
first_route=1
guard=0
rguard=0
settled=0

while :; do
	# Look again soon if the last round was incomplete or inside a guard time.
	if [ "$settled" = 1 ] && [ "$start" -ge "$guard" ] && [ "$start" -ge "$rguard" ]; then
		wait_change "$IDLE"
	else
		wait_change "$INTERVAL"
	fi
	start=$SECONDS
	settled=0
	read -r dev prof <<<"$(dev_active | tr '|' ' ')"
	[ -n "${dev:-}" ] || continue
	cfg=$(get_cfg)
	[ -n "$cfg" ] || continue
	pkey=$(cfg_for_profile "$prof")

	if [ "$first" = 1 ]; then
		# The saved ALSA control is the user's last choice; make the
		# desktop profile follow it at login.
		target=$(profile_for_cfg "$cfg")
		if [ -n "$target" ] && [ "$pkey" != "$cfg" ]; then
			if set_profile "$dev" "$target"; then
				pkey="$cfg"
				last_cfg="$cfg"
				last_prof="$pkey"
				guard=$((SECONDS + 6))
			fi
		fi
		first=0
	elif [ "$SECONDS" -lt "$guard" ]; then
		: # an ACP profile switch takes a moment to settle
	elif [ "$cfg" != "$last_cfg" ]; then
		target=$(profile_for_cfg "$cfg")
		if [ -n "$target" ] && [ "$pkey" != "$cfg" ]; then
			if set_profile "$dev" "$target"; then
				pkey="$cfg"
				last_cfg="$cfg"
				last_prof="$pkey"
				guard=$((SECONDS + 6))
			fi
		fi
	elif [ "$pkey" != "$last_prof" ] && [ -n "$pkey" ]; then
		if set_cfg "$pkey"; then
			cfg="$pkey"
			last_cfg="$cfg"
			last_prof="$pkey"
			guard=$((SECONDS + 4))
		fi
	fi

	# The GNOME sound panel exposes the "Headphones" / "Line Out" routes of
	# the analog profile.  Keep them in step with the ACM relay.
	out=$(get_out)
	ridx=$(route_current "$dev")
	rname=""
	[ -n "$ridx" ] && rname=$(route_name "$dev" "$ridx")
	want=""
	case "$rname" in
		*headphones*) want="Headphone" ;;
		*lineout*|*speaker*) want="Speakers" ;;
	esac

	sink=$(sink_node)
	vol=""
	mute=0
	if [ -n "$sink" ]; then
		vol=$(get_volume "$sink")
		mute=$(is_muted "$sink")
	fi

	if [ "$first_route" = 1 ]; then
		idx=$(route_for_out "$out")
		[ -n "$idx" ] && set_route "$idx"
		# Keep the level we had before the route was restored.
		set_volume "$sink" "$vol" "$mute"
		first_route=0
		rguard=$((SECONDS + 3))
	elif [ "$SECONDS" -ge "$rguard" ] && [ "$rname" != "$last_route" ] &&
	     [ -n "$want" ] && [ "$want" != "$out" ]; then
		# A route change made from the desktop restored that route's own
		# saved volume; put the previous one back.
		set_out "$want" && out="$want"
		set_volume "$sink" "$last_vol" "$last_mute"
		vol="$last_vol"
		mute="$last_mute"
		rguard=$((SECONDS + 3))
	elif [ "$SECONDS" -ge "$rguard" ] && [ -n "$out" ] && [ "$out" != "$last_out" ]; then
		# The ACM knob or the GUI changed the output; changing the route
		# below would restore the other route's volume, so re-apply it.
		idx=$(route_for_out "$out")
		if [ -n "$idx" ]; then
			set_route "$idx"
			set_volume "$sink" "$vol" "$mute"
		fi
		rguard=$((SECONDS + 3))
	fi

	if [ "$SECONDS" -ge "$guard" ]; then
		last_cfg="$cfg"
		last_prof="$pkey"
	fi
	last_out="$out"
	last_route="$rname"
	[ -n "$vol" ] && last_vol="$vol"
	[ -n "$sink" ] && last_mute="$mute"
	settled=1
done
