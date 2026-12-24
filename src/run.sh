#!/bin/bash
# DP855 Panel Bind
# Copyright (C) 2026 Vladislav Chuenko (b1liboba)
# SPDX-License-Identifier: GPL-3.0-or-later
# Additional terms under GPLv3 section 7 apply - see the NOTICE file.
# run.sh — the bundle runner (launched by the index.html loader from a temp dir, or shipped on a USB
# stick). It does: preflight (arch/OS/power/network) -> resolve the third-party tconctl
# (env -> cache -> release -> extract) behind a codesign gate -> safety guards -> launch the flasher
# under caffeinate (full-screen dashboard by default, or the linear engine without a controlling tty).
#
# Runner flags (everything else is passed through to the flasher): --version (print version and exit),
#   --selftest (checks only, no flash), --dash/--no-dash (force/disable the dashboard), --ipsw <dir>
#   (local source for the tconctl extract fallback), --no-cache, --install <dir> (prepare a portable
#   stick). Anything else -> tcon_flasher_av.sh.
set -u
VERSION=1.0.0
SELF="$(cd "$(dirname "$0")" && pwd)"
. "$SELF/lib.sh"            # shared helpers (verify_tconctl)
BASE="${APP_BASE_URL:-}"
# The IPSW URL (tconctl extract fallback + --install bodies) is resolved per-Mac via lib.sh
# (reference version -> mesu catalog); no hand-maintained pin. TCON_IPSW_URL overrides it.

SELFTEST=0; IPSW_SRC="${TCON_IPSW:-}"; NOCACHE="${TCON_NO_CACHE:-0}"; INSTALL=""; PASS=""; USEDASH="${DASH:-auto}"
while [ $# -gt 0 ]; do case "$1" in
  --version|-V) printf 'DP855 Panel Bind %s\nDP855 Panel Bind - original work by Vladislav Chuenko (b1liboba) (https://github.com/b1liboba/DP855)\nCopyright (C) 2026 Vladislav Chuenko (b1liboba). License GPL-3.0-or-later. NO WARRANTY. Full text: --license\n' "$VERSION"; exit 0;;
  --license) cat "$SELF/NOTICE" "$SELF/LICENSE" 2>/dev/null || echo "see https://github.com/b1liboba/DP855"; exit 0;;
  --selftest) SELFTEST=1; shift;;
  --dash) USEDASH=1; shift;;            # force the full-screen tcon_dash.sh interface
  --no-dash) USEDASH=0; shift;;         # force the linear path (engine directly, no interface)
  --ipsw) IPSW_SRC="$2"; shift 2;;
  --no-cache) NOCACHE=1; shift;;
  --install) INSTALL="$2"; shift 2;;   # prepare a portable stick: code + tconctl + all bodies (offline-except-TSS)
  *) PASS="$PASS $1"; shift;;
esac; done
# Dashboard is the DEFAULT: use it when there is a controlling terminal and the dashboard is bundled;
# otherwise fall back to the linear path (ssh without a tty / pipeline). Sub-shell ( ), not { }: a
# redirection error on the ':' builtin would abort the whole shell in POSIX sh.
if [ "$USEDASH" = auto ]; then
  if [ -f "$SELF/tcon_dash.sh" ] && ( : </dev/tty ) 2>/dev/null; then USEDASH=1; else USEDASH=0; fi
fi

say(){ printf '\n=== %s ===\n' "$*" >&2; }
note(){ printf '  %s\n' "$*" >&2; }
die(){ printf '\n[FAIL] %s\n' "$*" >&2; exit 1; }
# reboot_mac — invoked only when the dashboard leaves the reboot marker (READY + ENTER). shutdown does not
# save open documents; this runs on a repair stand after a successful burn, so there is nothing to save.
reboot_mac(){
  say "rebooting the Mac"
  if [ "$(id -u)" = 0 ]; then shutdown -r now 2>/dev/null || reboot
  else sudo -n true 2>/dev/null || note "enter the password to reboot (or reboot from the Apple menu)"; sudo shutdown -r now
  fi || note "[warn] automatic reboot failed - reboot the Mac by hand."
}

# --- mode R (zero-footprint, tmp) vs P (from a stick: logs/cache go to the stick) ---
case "$SELF" in
  /Volumes/*) MODE=P; MEDIA="$(printf '%s' "$SELF" | sed -E 's#(/Volumes/[^/]+).*#\1#')";;
  *)          MODE=R; MEDIA="";;
esac

# --- cache for the third-party file ---
if [ "$MODE" = P ] && [ -n "$MEDIA" ]; then CACHE="$MEDIA/.dp855-cache"; else CACHE="${XDG_CACHE_HOME:-$HOME/Library/Caches}/tcon-flasher"; fi
# rev16: the no-install mode (R) leaves nothing on the Mac, so it never writes the cache: tconctl goes into WORK,
# which is wiped on exit. Only a stick (P) keeps a cache, on the stick itself. An existing cache is still read.
can_cache(){ [ "$MODE" = P ] || return 1; [ "$NOCACHE" != 1 ] || return 1; mkdir -p "$CACHE" 2>/dev/null && [ -w "$CACHE" ]; }

# --- WORK (flasher temp files): mode R -> tmp; P -> stick ---
if [ "$MODE" = P ] && [ -n "$MEDIA" ]; then WORK="$MEDIA/.dp855-work"; else WORK="${TMPDIR:-/tmp}/dp855-work"; fi
mkdir -p "$WORK" 2>/dev/null || WORK="${TMPDIR:-/tmp}/dp855-work"
mkdir -p "$WORK" 2>/dev/null || true
# zero-footprint (mode R, no debug): wipe WORK (chip-id / ticket / image) on exit. P/stick keeps logs.
# rev7#1: NEVER wipe WORK under a live engine. If run.sh/caffeinate are killed from outside mid-write, the
# engine (orphaned but ignoring HUP) keeps writing from WORK — stay off it while its pidfile points at a
# live process. On a normal exit the engine is already gone, so WORK is wiped as before.
export TCON_ENGINE_PIDFILE="${TCON_ENGINE_PIDFILE:-$WORK/.engine.pid}"
cleanup_work(){
  _ep=$(cat "$TCON_ENGINE_PIDFILE" 2>/dev/null)
  # rev8: a cancelled engine may still be exiting (e.g. Ctrl-C in linear mode, where run.sh sees the pidfile
  # before the engine has left) — give it up to 3s to go before deciding it is alive, so a normal cancel
  # still wipes WORK. An engine that truly keeps writing ignores signals and is still alive after the wait.
  _i=0; while [ -n "$_ep" ] && kill -0 "$_ep" 2>/dev/null && [ "$_i" -lt 15 ]; do sleep 0.2; _i=$((_i+1)); done
  if [ -n "$_ep" ] && kill -0 "$_ep" 2>/dev/null; then
    printf '[warn] engine (pid %s) is still running - keeping %s\n' "$_ep" "$WORK" >&2; return 0
  fi
  rm -rf "$WORK" 2>/dev/null
}
# rev12: also stop the sudo keep-alive (started in preflight) on exit; WORK is wiped only in mode R/no-debug.
on_exit(){ [ -n "${SUDO_KA:-}" ] && kill "$SUDO_KA" 2>/dev/null && wait "$SUDO_KA" 2>/dev/null   # rev13: wait() swallows bash's "Terminated: 15" job notice for the killed keep-alive
  if [ "$MODE" = R ] && [ "${DASH_DEBUG:-0}" != 1 ]; then cleanup_work; fi; }
trap on_exit EXIT

sha256(){ if command -v shasum >/dev/null 2>&1; then shasum -a 256 "$1" 2>/dev/null | awk '{print $1}';
          elif command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" 2>/dev/null | awk '{print $1}'; else echo ""; fi; }

# verify_tconctl() is provided by lib.sh (sourced above).
# rev15: the tconctl published next to the loader is pinned by SHA-256 in data/tconctl.sha256 — a file inside
# the bundle, which the loader has already verified. An empty or missing pin means "no pin" (a fork that
# publishes no binary). On a mismatch the download is ignored and resolution falls through to the IPSW extract.
pin_ok(){ [ -f "$SELF/data/tconctl.sha256" ] || return 0
  _pin=$(tr -d ' \r\n' < "$SELF/data/tconctl.sha256"); [ -n "$_pin" ] || return 0
  [ "$(sha256 "$1")" = "$_pin" ] && return 0
  note "hosted tconctl rejected: its SHA-256 does not match data/tconctl.sha256"; return 1; }

# ---------- preflight ----------
say "preflight"
[ "$(uname -m)" = arm64 ] || die "not Apple Silicon."
# rev12: root for the hardware channel. The engine talks to the panel through sudo; ask for the password
# HERE, in the plain terminal, BEFORE the full-screen panel takes the keyboard (raw mode + alt-screen would
# make the sudo prompt un-typable). Then keep the sudo timestamp fresh for the whole session — the vendor
# card can linger past sudo's 5-minute default. root/recovery and --selftest/--install are unaffected.
SUDO_KA=""
if [ "$(id -u)" != 0 ] && [ "$SELFTEST" != 1 ] && [ -z "$INSTALL" ]; then
  command -v sudo >/dev/null 2>&1 || die "root is required: start from recoveryOS or as root."
  if ! sudo -n true 2>/dev/null; then
    note "an administrator password is needed to talk to the display controller"
    sudo -v -p "  Password for %u: " || die "sudo was not authorized - run again and enter the password, or start with sudo."
  fi
  ( while kill -0 $$ 2>/dev/null; do sudo -n true 2>/dev/null; sleep 30; done ) </dev/null >/dev/null 2>&1 & SUDO_KA=$!   # rev13: detach fds — else the loop's sleep 30 holds a pipe open after exit
fi
note "host: $(sw_vers -productVersion 2>/dev/null || echo '?')  $(sw_vers -productName 2>/dev/null)  (uid=$(id -u), mode=$MODE)"
PWR="$(pmset -g batt 2>/dev/null | head -1)"; note "power: ${PWR:-?}"
case "$PWR" in *'AC Power'*) AC=1;; *) AC=0; note "[warn] NOT on AC — a charger is required for write/burn (ER5)";; esac
if curl -sI -m 8 https://gs.apple.com/TSS/controller 2>/dev/null | grep -qi '^Server: Apple'; then NET=1; note "TSS route: direct (Server: Apple)";
else NET=0; note "[warn] no direct route to gs.apple.com (network/VPN/proxy) — TSS will fail (ER7)"; fi

# ---------- resolve tconctl ----------
say "third-party tconctl"
TC=""
if [ -n "${TCON_VENDOR_FILE:-}" ] && verify_tconctl "${TCON_VENDOR_FILE:-}"; then TC="$TCON_VENDOR_FILE"; note "source: env TCON_VENDOR_FILE";
elif [ -f "$CACHE/tconctl" ] && verify_tconctl "$CACHE/tconctl"; then TC="$CACHE/tconctl"; note "source: cache $CACHE/tconctl";
elif [ -f "$SELF/bin/tconctl" ] && verify_tconctl "$SELF/bin/tconctl"; then TC="$SELF/bin/tconctl"; note "source: stick $SELF/bin/tconctl";
elif [ -n "$BASE" ] && curl -fsSL "$BASE/tconctl" -o "$WORK/tconctl.dl" 2>/dev/null && verify_tconctl "$WORK/tconctl.dl" && pin_ok "$WORK/tconctl.dl"; then
  chmod +x "$WORK/tconctl.dl"; TC="$WORK/tconctl.dl"
  if can_cache; then cp "$TC" "$CACHE/tconctl" && chmod +x "$CACHE/tconctl" && TC="$CACHE/tconctl" && note "source: release -> cache $CACHE/tconctl"; else note "source: release (no cache)"; fi
elif [ -f "$SELF/extract_tconctl.sh" ]; then
  OUTEXP="$CACHE/tconctl"; can_cache || OUTEXP="$WORK/tconctl"
  if [ -n "$IPSW_SRC" ]; then
    note "release unavailable — extract fallback from local IPSW $IPSW_SRC"
    bash "$SELF/extract_tconctl.sh" --ipsw "$IPSW_SRC" --out "$OUTEXP" >&2 && verify_tconctl "$OUTEXP" && TC="$OUTEXP"
  else
    note "release unavailable — extract fallback via Range from the resolved IPSW (once -> cache)"
    _ipu=$(ipsw_url_for_this_mac) && bash "$SELF/extract_tconctl.sh" --url "$_ipu" --out "$OUTEXP" >&2 && verify_tconctl "$OUTEXP" && TC="$OUTEXP"
  fi
fi
[ -n "$TC" ] || die "tconctl not obtained (none of env/cache/release/extract). Set TCON_VENDOR_FILE or --ipsw <dir>."
# exFAT without the exec bit: keep an executable copy in WORK
RUNTC="$TC"; if ! [ -x "$TC" ] || [ "$MODE" = P ]; then cp "$TC" "$WORK/tconctl.run" 2>/dev/null && chmod +x "$WORK/tconctl.run" && RUNTC="$WORK/tconctl.run"; fi
note "tconctl ready: $TC ($(sha256 "$TC" | cut -c1-16)…)"

# rev17: a valid Apple signature is not enough - the binary must actually START on this Mac.
#  - rc 137 (SIGKILL at launch): the regular system refuses it. tconctl is signed with a platform
#    identifier, and the installed macOS runs such a binary only if it lists it in its trust cache; tconctl
#    ships in the restore image, not in macOS (kernel log: "binary has platform identifier but is not in
#    the trustcache"). In the regular system no version gets past this while System Integrity Protection
#    is on, a copy from the same macOS build included. recoveryOS is different: it starts tconctl with
#    SIP on and Full Security (rev18: checked on M1, M1 Pro and M2 Macs, recoveryOS 26.7.3 to 27.2.1, with
#    three tconctl versions), so the tool is meant to be run from recoveryOS. A Mac with M5 is reported to
#    refuse it in recoveryOS too (Mac17,2): there the way out is SIP off, and the message below says so.
#    With SIP off the regular system starts it (two binds done that way: Mac14,9 / 14.5, Mac17,2 / 27.2.1).
#  - any other signal (dyld abort): this copy needs system functions this macOS does not have, e.g. the
#    one built for macOS 27 on macOS 14 ("Symbol not found: _IOAVDisplayMemoryRead64").
# Both used to surface only later, in the interface, as "Panel is not responding". Only a death by signal
# counts; an ordinary exit code, failing or not, means the binary started. The trailing `exit` keeps bash
# from exec'ing the probe in place, so its "Killed: 9" notice goes to the sub-shell's /dev/null.
( "$RUNTC" -h >/dev/null 2>"$WORK/tconctl.start"; exit $? ) 2>/dev/null; _trc=$?
_twhy=$(grep -m1 . "$WORK/tconctl.start" 2>/dev/null | sed -E 's/^dyld\[[0-9]+\]: *//'); rm -f "$WORK/tconctl.start"
case "$_trc" in 130|143) exit "$_trc";; esac          # the user interrupted the probe
if [ "$_trc" = 137 ] && [ -n "$INSTALL" ]; then
  # preparing a stick is normal in a system that will not start tconctl: say so in a line, not as a failure
  note "[note] tconctl does not start in this system while System Integrity Protection is on."
  note "       That is fine for preparing the stick. Use the stick from recoveryOS, or turn SIP"
  note "       off and it will work from macOS as well."
elif [ "$_trc" -gt 128 ]; then
  if [ "$_trc" = 137 ] && [ "$(sysctl -n hw.osenvironment 2>/dev/null)" = recoveryos ]; then
    note "[!] this recoveryOS refused to start Apple's tconctl (killed at launch). This is not a panel"
    note "    fault: the panel was never asked."
    note "    now: $(csrutil status 2>/dev/null || echo 'csrutil status unavailable')"
    note "    Turn System Integrity Protection off right here:  csrutil disable"
    note "    then restart and run this tool again, in macOS or in recoveryOS."
    note "    Afterwards, in recoveryOS:  csrutil enable"
  elif [ "$_trc" = 137 ]; then
    note "[!] macOS refused to start Apple's tconctl (killed at launch). This is not a panel fault:"
    note "    the panel was never asked. tconctl is not part of the installed macOS, and the regular"
    note "    system does not run it while System Integrity Protection is on."
    note "    now: $(csrutil status 2>/dev/null || echo 'csrutil status unavailable')"
    note "    Run this tool from recoveryOS - nothing has to be changed there: shut the Mac down, hold"
    note "    the power button -> Options, join Wi-Fi, open Utilities -> Terminal, run the same command."
    note "    (On a Mac with M5 recoveryOS refuses it too; the tool will then say what to do.)"
  else
    note "[!] this copy of Apple's tconctl cannot start on macOS $(sw_vers -productVersion 2>/dev/null || echo '?') (signal $((_trc-128)))."
    [ -n "$_twhy" ] && note "    $_twhy"
    note "    It was built for a different macOS version. This is not a panel fault: the panel was never asked."
  fi
  [ -n "$INSTALL" ] || die "tconctl cannot start on this Mac (see above)."
  note "[warn] preparing the stick anyway - it can be used on another Mac"
fi

# ---------- --install: prepare a portable stick (offline-except-TSS) ----------
if [ -n "$INSTALL" ]; then
  say "preparing portable stick: $INSTALL"
  [ -d "$INSTALL" ] || die "no media directory $INSTALL (mount the stick)."
  D="$INSTALL/DP855"; mkdir -p "$D/bin" "$D/firmware" "$D/data" || die "cannot create $D (permissions/space?)."
  for f in run.sh lib.sh tcon_dash.sh ui.sh tcon_flasher_av.sh tconctl_fsm.sh b64.pl extract_tconctl.sh fetch_body.sh ipsw_range.pl ipsw_catalog.pl; do
    [ -f "$SELF/$f" ] && cp "$SELF/$f" "$D/$f"; done
  for f in LICENSE NOTICE; do [ -f "$SELF/$f" ] && cp "$SELF/$f" "$D/$f"; done   # GPL: the licence travels onto the stick too
  [ -d "$SELF/i18n" ] && cp -R "$SELF/i18n" "$D/i18n"
  cp "$SELF"/data/* "$D/data/" 2>/dev/null
  cp "$TC" "$D/bin/tconctl" && chmod +x "$D/bin/tconctl"; note "tconctl -> $D/bin/tconctl"
  IPSWURL=$(ipsw_url_for_this_mac) || die "could not resolve the IPSW URL (reference/catalog unreachable)."
  note "fetching all DP855 bodies from the IPSW (Range, single CD pass)…"
  perl "$SELF/ipsw_range.pl" "$IPSWURL" "$D/firmware" 'Firmware/DP855/.*\.bin$' >&2 || die "fetching bodies failed."
  perl "$SELF/ipsw_range.pl" "$IPSWURL" "$D/firmware" 'Firmware/DP855/.*\.bin\.plist$' >&2 || true
  n="$(ls "$D/firmware"/*.bin 2>/dev/null | grep -vc '\.plist')"
  printf '\n[OK] Stick ready: %s  (bodies: %s)\n' "$D" "$n" >&2
  printf '   Offline run (only TSS needs the network):\n     bash %s/run.sh\n' "$D" >&2
  exit 0
fi

# ---------- selftest: report only ----------
if [ "$SELFTEST" = 1 ]; then
  say "SELFTEST"
  note "MODE=$MODE AC=$AC NET=$NET CACHE=$CACHE WORK=$WORK"
  note "tconctl=$RUNTC"
  command -v codesign >/dev/null 2>&1 && note "codesign: $(codesign -dv "$RUNTC" 2>&1 | grep -i Identifier | head -1)"
  note "flasher: $([ -f "$SELF/tcon_flasher_av.sh" ] && echo "tcon_flasher_av.sh present" || echo "tcon_flasher_av.sh MISSING")"
  printf '\n[OK] SELFTEST passed: transport + tconctl resolution work. (no production flashing was run)\n' >&2
  exit 0
fi

# ---------- real run ----------
[ "$NET" = 1 ] || die "no route to TSS — disable VPN/proxy and retry."
PASS_TRIM="$(printf '%s' "$PASS" | sed 's/^ *//')"
if command -v caffeinate >/dev/null 2>&1; then CAF="caffeinate -di"; else CAF=""; note "[warn] no caffeinate — sleep is not blocked, stay at the Mac"; fi
trap '' HUP   # survive a terminal/window close during the write — never wipe WORK out from under a live engine
if [ "$USEDASH" = 1 ]; then
  # full-screen interface (CHECK -> vendor card -> work -> READY); AC gate is on the card; the dashboard
  # itself invokes the engine with --one-bank --fuse.
  [ -f "$SELF/tcon_dash.sh" ] || die "tcon_dash.sh not in the bundle."
  WDASH="${DASH_WORK:-$WORK}"; mkdir -p "$WDASH" 2>/dev/null || WDASH="$WORK"   # DASH_WORK -> logs/debug to the stick (else tmp=RAM)
  say "launching the interface"
  # shellcheck disable=SC2086  (intentional word-splitting of $CAF)
  RBF="$WDASH/.reboot.$$"; rm -f "$RBF"     # per-run reboot marker: a stale one must never trigger a reboot
  $CAF env TCONCTL="$RUNTC" TCON_WORK="$WDASH" TCON_REBOOT_FLAG="$RBF" DASH_DEBUG="${DASH_DEBUG:-0}" DASH_DRY="${DASH_DRY:-0}" bash "$SELF/tcon_dash.sh" $PASS_TRIM </dev/tty
  if [ -f "$RBF" ]; then rm -f "$RBF"
    [ "$MODE" = R ] && [ "${DASH_DEBUG:-0}" != 1 ] && cleanup_work   # wipe WORK before the reboot (the EXIT trap won't run across it)
    reboot_mac
  fi
else
  say "launching the flasher"
  case " $PASS_TRIM " in *" --dry "*) : ;; *) [ "$AC" = 1 ] || die "connect a charger (power loss during the irreversible burn = brick).";; esac
  note "WARNING: do not close the lid, disconnect the display, or cut power until write+burn finish."
  [ -f "$SELF/tcon_flasher_av.sh" ] || die "tcon_flasher_av.sh not in the bundle."
  # shellcheck disable=SC2086  (intentional word-splitting of $PASS_TRIM and $CAF)
  $CAF env TCONCTL="$RUNTC" TCON_WORK="$WORK" bash "$SELF/tcon_flasher_av.sh" --via tconctl $PASS_TRIM
fi
