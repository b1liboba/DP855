#!/bin/sh
# DP855 Panel Bind
# Copyright (C) 2026 Vladislav Chuenko (b1liboba)
# SPDX-License-Identifier: GPL-3.0-or-later
# Additional terms under GPLv3 section 7 apply - see the NOTICE file.
# Output discipline (ui.sh): ANSI color is OFF when output is not a TTY, under NO_COLOR, or
# TERM=dumb; non-ASCII glyphs are used only in a UTF-8 locale. Rendering helpers emit no ESC
# when color is off. (A real TTY and terminal-restore-on-exit are in the manual checklist.)
. "$TESTDIR/lib.sh"
ESC=$(printf '\033')

# Source ui.sh in a clean subshell with the given env; echo "UI_COLOR UI_UTF".
# stdout inside $(...) is a pipe, so UI_FD=1 is never a TTY -> exercises the color-off paths.
probe(){ ( SELF="$SRC"; UI_FD=1; eval "$1"; . "$SRC/ui.sh"; printf '%s %s' "$UI_COLOR" "$UI_UTF" ); }

r=$(probe 'LC_ALL=en_US.UTF-8');              assert_eq "color off when not a TTY"   "0" "${r% *}"
r=$(probe 'LC_ALL=en_US.UTF-8');              assert_eq "utf on in UTF-8 locale"     "1" "${r#* }"
r=$(probe 'LC_ALL=C');                        assert_eq "utf off in C locale"        "0" "${r#* }"
r=$(probe 'NO_COLOR=1; LC_ALL=en_US.UTF-8');  assert_eq "color off under NO_COLOR"    "0" "${r% *}"
r=$(probe 'TERM=dumb; LC_ALL=en_US.UTF-8');   assert_eq "color off under TERM=dumb"   "0" "${r% *}"

out=$( ( SELF="$SRC"; UI_FD=1; LC_ALL=C; . "$SRC/ui.sh"; ui_kv "Model" "MacX" ) )
assert_not_contains "ui_kv emits no ANSI when color off" "$out" "$ESC"
assert_contains     "ui_kv prints label and value"       "$out" "Model"
