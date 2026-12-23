# Manual test checklist (hardware / recoveryOS)

The automated suite (`make test`) covers everything that does not require real hardware:
loader, argument handling, output modes, `tconctl` resolution and build/integrity. It runs on
fakes and never performs an irreversible action.

The items below **cannot** be automated — they touch a real DP855 panel, OTP fuses and
recoveryOS. Run them by hand and record the result before cutting a release. **Never skip the
dry run before a burn.**

## Per-release record — fill in what was verified

| # | Check | Mac model | macOS | Date | Result |
|---|-------|-----------|-------|------|--------|
| 1 | `--dry` end-to-end on a **virgin** panel (query → TSS `STATUS=0` → image built, nothing written) | | | | |
| 2 | Live one-bank write + OTP burn on a virgin panel (`SDOM`+`PROD` fused, `RC=0`) | | | | |
| 3 | Picture present after reboot (panel comes up as native) | | | | |
| 4 | Applicability gate stops on an already-fused panel (nothing written) | | | | |
| 5 | Vendor card lists only the X-package's real vendors; operator selection works | | | | |
| 6 | recoveryOS: loader runs, `tconctl` resolves, dry run completes | | | | |
| 7 | Portable USB (`--install`) prepared, then offline run from it (only TSS online) | | | | |
| 8 | Terminal restored (colors/cursor) after a normal run | | | | |
| 9 | `Ctrl-C`/`Ctrl-Z` after ENTER is IGNORED — the burn runs to completion, never half-interrupted | | | | |
| 10 | Window closed on a WAIT screen (vendor / READY / error) → dashboard exits by itself (no spin; caffeinate released, WORK cleaned) | | | | |
| 11 | Window closed DURING prepare (body fetch / TSS, before the write) → engine aborts BEFORE any write or burn (nothing fused) | | | | |
| 12 | Window closed DURING the write/burn → the burn runs to completion (the whole chain inherits ignore-HUP), terminal released afterwards | | | | |
| 13 | Engine failure AFTER the first panel write → "DO NOT reboot — rerun now" is shown (full-screen error screen AND kept in the scrollback) | | | | |
| 14 | READY screen: ENTER reboots the Mac (`shutdown -r now`), ESC exits without rebooting; the panel comes up native after the reboot | | | | |
| 15 | A key (ENTER) typed during CHECK or the write does NOT fire on the next screen — the buffer is flushed before WARNING/READY | | | | |

Notes on the signal/terminal items (no CI seam — see `test/t_burn_safety.sh`):
- #9 is enforced by `stty -isig` on the whole process group from ENTER (`tcon_dash.sh` `run_engine`).
- #10/#11 rely on a closed controlling terminal making `open(/dev/tty)` fail (ENXIO on macOS) — verify
  this holds on the target macOS. #11 also depends on the engine's pre-point-of-no-return terminal check.
- #12 works because `run.sh`'s `trap '' HUP` is inherited (ignore-on-entry) by caffeinate/dashboard/engine.
- #13: the engine writes `@COMMIT` at its first panel write; a later failure sets `NOREBOOT` in the
  dashboard, which renders `err.noreboot1/2` on the error screen and echoes them to the scrollback.

## Not verified automatically at all
- A real OTP burn is irreversible and is exercised only by hand, on a virgin/sacrificial stand.
- Behaviour under genuine power loss / lid close during a burn (guarded by on-screen warnings,
  not by code).
- Prepare cannot hang forever: `ipsw_range.pl` curl now has connect + stall timeouts, but a specific
  flaky-network behaviour is only observed on a real stand.
