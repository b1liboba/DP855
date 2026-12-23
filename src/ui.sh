# DP855 Panel Bind
# Copyright (C) 2026 Vladislav Chuenko (b1liboba)
# SPDX-License-Identifier: GPL-3.0-or-later
# Additional terms under GPLv3 section 7 apply - see the NOTICE file.
# ui.sh — operator interface layer for the install-less DP855 flasher (source it: . ui.sh).
# Per the design spec (clig.dev / NO_COLOR / sysexits): all UI goes to stderr; color/glyphs are
# detected from the environment; linear flow (no alt-screen); i18n defaulting to EN with EN fallback;
# exit codes 0/1/2/130. POSIX sh (works in system bash and in recovery). The sourcing script must set SELF.
#
# IMPORTANT: prints nothing to stdout — only to stderr (fd 2). stdout is reserved for machine-readable output.

# --- directories ---
UI_I18N="${UI_I18N:-$SELF/i18n}"

# --- UI output descriptor ---
# Default 2 (stderr). The flasher pipes its whole technical transcript to a log file (redirecting
# 1>&$UI_FD into the log), keeps the real terminal on a separate fd and sets UI_FD=<that fd> BEFORE
# sourcing ui.sh — then clean UI goes to the screen and engine noise (AV/curl/plutil) only to the log.
UI_FD="${UI_FD:-2}"

# --- environment detectors (once, at source time) ---
# styling is tied to the UI descriptor (all UI goes there) -> probe UI_FD
if [ -t "$UI_FD" ]; then UI_TTY=1; else UI_TTY=0; fi
# interactivity = a controlling terminal is available (stdin is the curl|sh body), NOT [ -t 0 ].
# Sub-shell ( ), NOT { }: in POSIX sh a redirection error on the ':' builtin aborts the whole shell;
# inside ( ) it only ends the sub-shell and the parent continues (the curl|sh-without-a-tty case).
UI_HAVE_TTY=0; if ( : </dev/tty ) 2>/dev/null; then UI_HAVE_TTY=1; fi
# color: only in a terminal, with no NO_COLOR and not TERM=dumb
if [ "$UI_TTY" = 1 ] && [ -z "${NO_COLOR:-}" ] && [ "${TERM:-}" != dumb ]; then UI_COLOR=1; else UI_COLOR=0; fi
# non-ASCII (frames/glyphs) only in a UTF-8 locale. POSIX precedence: LC_ALL, then LC_CTYPE, then LANG;
# the first one that is set decides (LC_ALL=C must win over LANG=en_US.UTF-8).
case "${LC_ALL:-${LC_CTYPE:-${LANG:-}}}" in
  *UTF-8*|*UTF8*|*utf-8*|*utf8*) UI_UTF=1;; *) UI_UTF=0;;
esac

# --- palette (16 ANSI + bold; no background, no black/white) ---
_ui_style(){
  _E=$(printf '\033')
  if [ "$UI_COLOR" = 1 ]; then
    C_RST="${_E}[0m"; C_B="${_E}[1m"; C_R="${_E}[31m"; C_G="${_E}[32m"; C_Y="${_E}[33m"; C_DIM="${_E}[2m"
  else
    C_RST=""; C_B=""; C_R=""; C_G=""; C_Y=""; C_DIM=""
  fi
  if [ "$UI_UTF" = 1 ]; then
    S_OK="✓"; S_WARN="⚠"; S_ERR="✗"; S_ARR="→"; S_BUL="•"; UI_FILL="█"; UI_EMPTY="░"
  else
    S_OK="[OK]"; S_WARN="[!]"; S_ERR="[X]"; S_ARR="->"; S_BUL="-"; UI_FILL="#"; UI_EMPTY="-"
  fi
}
_ui_style

# --- i18n ---
UI_LANG="${TCON_LANG:-en}"
# t <key> [printf-args...] -> print the translation (WITHOUT a trailing newline). Fallback: chosen -> en -> key.
# \r is stripped from values (guards against CRLF in a translation file).
t(){
  _k=$1; shift 2>/dev/null
  _v=$(awk -F'\t' -v k="$_k" '$1==k{sub(/^[^\t]*\t/,"");gsub(/\r/,"");print;exit}' "$UI_I18N/$UI_LANG" 2>/dev/null)
  [ -n "$_v" ] || _v=$(awk -F'\t' -v k="$_k" '$1==k{sub(/^[^\t]*\t/,"");gsub(/\r/,"");print;exit}' "$UI_I18N/en" 2>/dev/null)
  [ -n "$_v" ] || _v="$_k"
  # shellcheck disable=SC2059
  printf "$_v" "$@"
}
# ui_set_lang <code> — switch language (--lang/TCON_LANG). Non-EN needs a UTF-8 locale and the file to exist.
ui_set_lang(){
  _l="$1"
  [ -f "$UI_I18N/$_l" ] || { ui_warn "$(t m.lang.na "$_l")"; return; }
  if [ "$_l" != en ] && [ "$UI_UTF" != 1 ]; then ui_warn "$(t m.lang.utf)"; return; fi
  UI_LANG="$_l"
}

# --- output (everything to stderr) ---
ui_hdr(){  printf '\n%s%s%s\n' "$C_B" "$1" "$C_RST" >&$UI_FD; }
ui_line(){ printf '  %s\n' "$1" >&$UI_FD; }
ui_gap(){  printf '\n' >&$UI_FD; }
# _ui_pad <text> <width> — pad with spaces to a width in CHARACTERS (not bytes; ${#} is locale-aware) ->
# aligns Cyrillic/UTF and labels longer than the column.
_ui_pad(){ _pt="$1"; _pw="$2"; _pd=$(( _pw - ${#_pt} )); [ "$_pd" -lt 0 ] && _pd=0; printf '%s%*s' "$_pt" "$_pd" ""; }
# key:value, aligned (key width 12 chars); 3rd arg = value color (C_G/C_Y/C_R), optional.
ui_kv(){ printf '  %s: %s%s%s\n' "$(_ui_pad "$1" 12)" "${3:-}" "$2" "$C_RST" >&$UI_FD; }
ui_ok(){   printf '  %s%s %s%s\n' "$C_G" "$S_OK"   "$1" "$C_RST" >&$UI_FD; }
ui_warn(){ printf '  %s%s %s%s\n' "$C_Y" "$S_WARN" "$1" "$C_RST" >&$UI_FD; }
ui_bad(){  printf '  %s%s %s%s\n' "$C_R" "$S_ERR"  "$1" "$C_RST" >&$UI_FD; }
# error: 1-2 lines (\n allowed in $1), then exit. Default code 1. No stack traces, no help.
ui_die(){ printf '\n%s%s %s%s\n' "$C_R" "$S_ERR" "$1" "$C_RST" >&$UI_FD; exit "${2:-1}"; }

# --- input from /dev/tty ---
# ui_prompt <label> -> line on stdout; code 2 if there is no terminal
ui_prompt(){ [ "$UI_HAVE_TTY" = 1 ] || return 2; printf '  %s: ' "$1" >&$UI_FD; IFS= read -r _r </dev/tty || return 1; printf '%s' "$_r"; }
# ui_choose <label> <N> -> chosen number (1..N) on stdout; code 2 if there is no terminal. Caller prints the options.
ui_choose(){
  [ "$UI_HAVE_TTY" = 1 ] || return 2
  _p="$1"; _n="$2"
  while :; do
    printf '  %s [1-%s]: ' "$_p" "$_n" >&$UI_FD
    IFS= read -r _c </dev/tty || return 1
    case "$_c" in ''|*[!0-9]*) continue;; esac
    if [ "$_c" -ge 1 ] && [ "$_c" -le "$_n" ]; then printf '%s' "$_c"; return 0; fi
  done
}
# ui_confirm_triple <prompt> — confirm with a TRIPLE Enter plus a counter. 0=confirmed, 1=cancelled, 2=no terminal.
# Note: a held Enter (auto-repeat) can run through the counter — the counter is visible, but this is a deliberate hold.
ui_confirm_triple(){
  [ "$UI_HAVE_TTY" = 1 ] || return 2
  printf '  %s\n' "$1" >&$UI_FD
  _i=1
  while [ "$_i" -le 3 ]; do
    printf '    %s(%s/3)%s ' "$C_DIM" "$_i" "$C_RST" >&$UI_FD
    IFS= read -r _ans </dev/tty || { printf '\n' >&$UI_FD; return 1; }   # EOF/Ctrl-D = cancel
    [ -z "$_ans" ] || { printf '\n' >&$UI_FD; return 1; }                # any non-empty input = cancel
    printf '%s%s%s\n' "$C_G" "$S_OK" "$C_RST" >&$UI_FD
    _i=$((_i+1))
  done
  return 0
}

# --- progress (deterministic bar on a tty; sparse threshold lines otherwise) ---
_ui_bar(){ _f=$1; _w=$2; _i=0; _s=""
  while [ "$_i" -lt "$_w" ]; do
    if [ "$_i" -lt "$_f" ]; then _s="$_s$UI_FILL"; else _s="$_s$UI_EMPTY"; fi
    _i=$((_i+1))
  done
  printf '%s' "$_s"; }
# ui_prog_begin <label> <total>
ui_prog_begin(){ _PL="$1"; _PT="$2"; _PLAST=-1; _PS=$(date +%s 2>/dev/null || echo 0)
  [ "$UI_TTY" = 1 ] || printf '  %s: 0%%\n' "$_PL" >&$UI_FD; }
# ui_prog <current>
ui_prog(){
  _c="$1"; [ "${_PT:-0}" -gt 0 ] || return 0
  _pct=$(( _c*100/_PT )); [ "$_pct" -gt 100 ] && _pct=100
  if [ "$UI_TTY" = 1 ]; then
    [ "$_pct" = "$_PLAST" ] && return 0
    _PLAST=$_pct
    _W=24; _fill=$(( _pct*_W/100 )); _bar=$(_ui_bar "$_fill" "$_W")
    _eta=""
    if [ "$_c" -gt 0 ] && [ "$_pct" -lt 100 ]; then
      _now=$(date +%s 2>/dev/null || echo 0); _el=$(( _now-_PS ))
      if [ "$_el" -gt 0 ]; then _tot=$(( _el*_PT/_c )); _r=$(( _tot-_el )); [ "$_r" -gt 0 ] && _eta=$(t m.eta "$_r"); fi
    fi
    printf '\r  %s [%s] %3d%%  %s' "$(_ui_pad "$_PL" 20)" "$_bar" "$_pct" "$_eta" >&$UI_FD
    [ "$_pct" = 100 ] && printf '\n' >&$UI_FD
  else
    for _th in 25 50 75 100; do
      if [ "$_PLAST" -lt "$_th" ] && [ "$_pct" -ge "$_th" ]; then printf '  %s: %s%%\n' "$_PL" "$_th" >&$UI_FD; _PLAST=$_th; fi
    done
  fi
}
# ui_prog_end — finish the bar line if it did not reach 100%
ui_prog_end(){ [ "$UI_TTY" = 1 ] && [ "${_PLAST:-100}" != 100 ] && printf '\n' >&$UI_FD; return 0; }

# ui_spin <label> <command...> — spinner for operations of unknown duration (e.g. TSS). Returns the command's code.
ui_spin(){
  _lab="$1"; shift
  if [ "$UI_TTY" != 1 ]; then printf '  %s...\n' "$_lab" >&$UI_FD; "$@"; return $?; fi
  "$@" & _pid=$!
  _sp='|/-\'; _i=0
  while kill -0 "$_pid" 2>/dev/null; do
    _ch=$(printf '%s' "$_sp" | cut -c $(( _i%4+1 )))
    printf '\r  %s%s ' "$(_ui_pad "$_lab" 20)" "$_ch" >&$UI_FD
    _i=$((_i+1)); sleep 0.2 2>/dev/null || sleep 1
  done
  wait "$_pid"; _rc=$?
  if [ "$_rc" = 0 ]; then printf '\r  %s%s%s%s\n' "$(_ui_pad "$_lab" 20)" "$C_G" "$(t rn.done)" "$C_RST" >&$UI_FD
  else printf '\r  %s%s%s%s\n' "$(_ui_pad "$_lab" 20)" "$C_R" "$S_ERR" "$C_RST" >&$UI_FD; fi
  return $_rc
}

# --- terminal restore (trap) ---
_ui_restore(){ [ "$UI_COLOR" = 1 ] && printf '%s' "$C_RST" >&$UI_FD; return 0; }
ui_init(){
  trap '_ui_restore; exit 130' INT
  trap '_ui_restore; exit 143' TERM
  trap '_ui_restore; exit 129' HUP
  trap '_ui_restore' EXIT
}
