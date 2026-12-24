# DP855 Panel Bind

An install-less flasher for the **Parade DP855** display timing controller in Apple Silicon
MacBook built-in panels. It brings up a **virgin panel** (new, not-yet-personalized glass) as the
Mac's native one: the panel serial taken from the Mac itself + firmware matching the Mac's SoC +
vendor matching the physical glass, with the OTP burn — in one command, without installing anything.

It runs right on the Mac being repaired and puts nothing on disk: all code and assets arrive over the
network into a temp directory and are removed on exit. It is run from recoveryOS, with nothing
switched off; a Mac with M5 needs one extra step ([Where to run it](#where-to-run-it)).

> ⚠️ **Purpose and responsibility.** This tool is for the **legitimate repair of your own hardware**
> (replacing a failed panel). The OTP burn is **irreversible**. All risk is on the operator. The
> authors are not liable for damaged hardware. By using the tool you confirm you are entitled to
> service the device.

---

## What goes wrong without binding

A replacement panel arrives with whatever firmware was left in its DP855 controller, of a random
generation. If it does not match the Mac the panel is installed in, this is what you can get.

**Binding** is what this tool does: it writes the configuration that belongs to your Mac into the panel's
controller and locks it there for good. The screens also call it *personalizing* and show a bound panel
as `FUSED`.

### MacBook Pro 14" and 16"

- **The colour presets may be missing.** Which presets macOS shows depends on the firmware generation
  stored in the controller. With the wrong one, Displays settings can offer only the generic `Colour LCD`
  profile (`Color LCD` in US English) instead of the XDR presets; with luck the presets are in place. True Tone and automatic
  brightness keep working either way.

  <img src="docs/img/problem/settings.png" alt="Displays settings before and after binding" width="760">

- **Apple's built-in diagnostics report an error:** "The firmware for the TCON (timing controller) on the
  display has an issue."

  <img src="docs/img/problem/diagnostics.png" alt="Apple diagnostics before and after binding" width="760">

- **Sometimes the notch is off.** In full-screen mode the notch area can stick out by a couple of
  millimetres. It depends on several things and does not always happen.

The two pictures are redrawn from photos of the screen.

### MacBook Air, and MacBook Pro 13"

- Colour profiles are not affected: `Colour LCD` is the normal profile on these models.
- **MacBook Air M1 to M3 and MacBook Pro 13":** the panel works normally. The only sign is the error in
  Apple's diagnostics.
- **On MacBook Air M4 and newer the lid angle sensor does not work until the panel is bound.** A panel left as it
  was shipped, with the [glue bridge](#before-you-install-a-new-panel-remove-the-glue-bridge) in place,
  shows a picture, but the screen stays on with the lid closed and the Mac does not go to sleep properly.
  The usual workaround, cutting the sensor's SPI line so that it works over its analog lines only, is a
  hack, and it makes Apple's diagnostics report an error for that sensor as well.
- With the bridge removed, which binding requires, the screen stays dark until the panel is bound (see
  [the glue bridge](#before-you-install-a-new-panel-remove-the-glue-bridge)).

After binding all of this is gone.

## Before you start

Check these first: once the glue bridge is wiped off, a MacBook Air panel stays dark until it is bound.

1. **You will run it from recoveryOS** ([Where to run it](#where-to-run-it)): nothing has to be switched
   off. A Mac with M5 is the exception: there System Integrity Protection is turned off first.
2. **Your Mac is in the table** in [Which vendors exist for which Mac](#which-vendors-exist-for-which-mac),
   and the vendor of your panel is listed for it. If it is not listed, do not use the panel on this Mac:
   put it into a model where it is (a BOE panel for MacBook Pro 14" goes into M3 or newer).
3. **The panel is new.** Ask the seller. A panel taken off another Mac is already bound and does not need
   this tool: it is paired through Apple's own diagnostics on a current macOS.
4. **You know the vendor of the glass** ([How to tell the vendor](#how-to-tell-the-vendor)). You will have
   to confirm it on the card, and the glass is easier to look at before the Mac is assembled.
5. **The glue bridge is removed** ([section below](#before-you-install-a-new-panel-remove-the-glue-bridge)).
6. **For the run itself:** the charger is connected, no VPN; on a MacBook Air the lid stays open, and M4 and
   M5 need an external monitor.

Good to know:

- The serial number written into the panel is that of the Mac's original panel; the tool reads it from
  the Mac.
- A bound panel can be moved to another Mac later, but it cannot be bound again.

## Where to run it

The tool talks to the display controller through `tconctl`, Apple's own service utility. It is signed by
Apple, but it is not part of the installed macOS, and the regular system does not let it start while System
Integrity Protection (SIP) is on. recoveryOS does, with nothing changed. So the tool is run from recoveryOS.

### M1 to M4: run it from recoveryOS

1. Shut the Mac down. Press and hold the power button until "Loading startup options" appears, choose
   **Options**, then **Continue**.
2. Join Wi-Fi (the icon at the right of the menu bar).
3. In the menu bar open **Utilities → Terminal** and run the command from [Run](#run-no-install).

Nothing is switched off, so there is nothing to restore afterwards.

### M5: turn SIP off first

On a Mac with M5, recoveryOS refuses `tconctl` as well, so SIP has to be off for the run:

1. Start up in recoveryOS as above, open **Utilities → Terminal** and run:

   ```sh
   csrutil disable
   ```

   Answer `y` and enter an administrator's name and password when asked.
2. Restart and run the tool, in macOS or in recoveryOS.
3. Once the panel is bound, start up in recoveryOS again and run

   ```sh
   csrutil enable
   ```

   then open **Utilities → Startup Security Utility** and check which mode is selected. Full Security can
   only be restored while the installed macOS is the current one; on an older macOS it stays reduced until
   the system is updated.

You do not have to work out which case is yours. If `tconctl` cannot start, the tool stops before the
full-screen panel and says what to do next (see
["macOS refused to start Apple's tconctl"](#macos-refused-to-start-apples-tconctl)).

## Before you install a new panel: remove the glue bridge

**Every new MacBook Air panel, M2 to M5, 13" and 15", any vendor.** New replacement panels come with a
blob of conductive glue that joins two neighbouring pads on the panel's flex cable. The pads are hidden
under a strip of black tape. The glue is put there so that the panel shows a picture without being bound
to a Mac.

Remove it **before** you install the panel. The two pads are the command (SPI) lines of the display
controller: while they are joined the panel works, but the tool cannot identify it and cannot bind it.

1. Peel the black tape back from the pads.
2. Wipe the conductive glue off with solvent on both sides, the pads and the tape, until none is left.
3. Put the tape back.

Where it is (the same place on every panel):

![Where the glue bridge is](docs/img/bridge/air-spi-bridge-where.jpg)

Close-up, tape already peeled back:

![The glue bridge, close-up](docs/img/bridge/air-spi-bridge-closeup.jpg)

### After the bridge is removed: getting a picture (MacBook Air)

With the bridge removed, a new MacBook Air panel stays dark until it is bound:

- **M2 and M3:** the picture appears once the Mac has started and you close and open the lid. Do that and
  run the tool on the built-in screen.
- **M4 and M5:** the picture does not appear even then. Connect an external monitor and run the tool on it.

While the tool works, keep the lid **open**: without the bridge, a panel under a closed lid gets no power
and cannot be bound. MacBook Pro panels do not go dark: they show a picture with or without the bridge.

### MacBook Pro 14" and 16"

On MacBook Pro panels the same bridge is rare, but check for it anyway. The pads are on the controller
board next to the Data Matrix code and can be covered by black tape. Look between the SPI data lines; the
test points are labelled (`SMOSI`, `SMISO`). Like on the Air, you can see it without a microscope. If
there is glue, remove it the same way.

![Pads to check, MacBook Pro 14 inch](docs/img/bridge/pro14-spi-pads.jpg)

![Pads to check, MacBook Pro 16 inch](docs/img/bridge/pro16-spi-pads.jpg)

## Run (no install)

In Terminal, in recoveryOS or in macOS ([Where to run it](#where-to-run-it)):

```sh
curl -fsSL https://b1liboba.github.io/DP855 | sh
```

Nothing else to type: all code and assets arrive over the network into a temporary directory and are
removed on exit; nothing is left on the Mac. A full-screen panel opens; from there it is keys only. If there is no controlling
terminal (e.g. ssh without a tty / a pipeline) it falls back to a linear text mode automatically;
force it with `--dash` / `--no-dash`.

1. **CHECK** — panel applicability (is the controller alive, is it already fused).
2. **Card** — confirm the glass vendor. The tool preselects the one it read from the panel, but that is
   only a hint: go by the **edge of the glass or the Data Matrix code on the controller board** (see
   [How to tell the vendor](#how-to-tell-the-vendor)), not by the paper label, which is often wrong.
   Connect the charger → **ENTER START**.
3. **Work** — progress (prepare → write → burn).
4. **READY** — press **ENTER**: the Mac restarts by itself; wait for the picture.

Every screen is shown in [What you will see](#what-you-will-see).

Interface language is English by default; Russian via `--lang ru` or **SPACE** on any screen.

### Requirements
- Apple Silicon Mac (macOS 11+): **recoveryOS**, or macOS with System Integrity Protection turned off; on a
  Mac with M5 it has to be off in either ([Where to run it](#where-to-run-it)).
- A connected **charger** (power loss during the burn = brick).
- **MacBook Air M2 to M5:** the lid kept open while the tool works; **M4 and M5** also need an external
  monitor (see [After the bridge is removed](#after-the-bridge-is-removed-getting-a-picture-macbook-air)).
- A **direct** route to Apple's server (`gs.apple.com`) — VPN/proxy break the signing request. The tool
  checks the route before it starts.
- root: in recoveryOS by default; in the regular system the tool asks for your administrator password once, up front (before the full-screen panel).

## What you will see

The tool is a full-screen panel inside Terminal. There are four screens and you only use keys.
On a MacBook Air M4 or M5 with a new panel you see them on the external monitor.
`SPACE` switches the language on any screen.

### 1. Check

<img src="docs/img/en/01-check.png" alt="Check screen" width="640">

Takes a few seconds. The tool asks the display controller what it is. Nothing is written.

### 2. Warning card: choose the vendor

<img src="docs/img/en/02-card.png" alt="Warning card" width="640">

- **Top block** is what the tool found: the route to Apple's server (`Network`), the panel state (`VIRGIN`
  = new, not bound to a Mac yet), the
  vendor it read from the panel, the charger, the Mac model and the serial number that will be written (that of the Mac's original
  panel, read from the Mac).
- **Vendor row**: the vendor the tool read from the panel is preselected. It is a hint, not a fact: the
  firmware in a new panel can be anything, and sometimes even the vendor recorded in it is wrong. Go by
  the glass ([How to tell the vendor](#how-to-tell-the-vendor)) and change the selection with `1` `2` `3`
  or the arrow keys if the glass says otherwise.
- `ENTER` starts. From this moment the process must not be interrupted. `ESC` exits and changes nothing.

Without a charger the start key is replaced by a red line and `ENTER` does nothing until you connect it:

<img src="docs/img/en/03-card-no-charger.png" alt="Card without a charger" width="640">

### 3. Work

<img src="docs/img/en/04-write.png" alt="Writing" width="640">

Three steps: prepare (seconds), write (about 3 minutes on an M1 MacBook Air), burn (under a second). The
card says about 5 minutes to be on the safe side.
The big number is the total progress. The screen may go dark for a few seconds; that is normal.
Do not close the lid, touch the keys or unplug the charger.

### 4. Ready

<img src="docs/img/en/05-ready.png" alt="Ready" width="640">

Press `ENTER`: the Mac restarts by itself. After the restart the panel works as the Mac's own. `ESC` leaves
without restarting; the panel takes over as the Mac's own only after a restart.

## If you see something else

### "This panel is already personalized"

<img src="docs/img/en/e1-already-bound.png" alt="The panel is already bound" width="640">

The panel is already bound. This cannot be undone or repeated, and this tool has nothing to do here: press
`ESC`. A used panel like this is paired through Apple's own diagnostics on a current macOS.

### "macOS refused to start Apple's tconctl"

```
  [!] macOS refused to start Apple's tconctl (killed at launch). This is not a panel fault:
      the panel was never asked. ...

[FAIL] tconctl cannot start on this Mac (see above).
```

This appears in the terminal before the full-screen panel opens. The panel has not been touched: you ran
the tool in the regular system with System Integrity Protection on. Run it from recoveryOS instead.

If the same appears in recoveryOS ("this recoveryOS refused to start Apple's tconctl"), the Mac is an M5:
turn SIP off first. Both are described in [Where to run it](#where-to-run-it).

### "Panel is not responding"

<img src="docs/img/en/e2-no-response.png" alt="The panel is not responding" width="640">

The Mac cannot talk to the panel's DP855 controller. Check that the
[glue bridge](#before-you-install-a-new-panel-remove-the-glue-bridge) is removed: every new MacBook Air
panel (M2 to M5) has it, MacBook Pro panels rarely. If it is removed, the fault is physical: the SPI link
between the Mac's processor and the controller.

### "DO NOT REBOOT OR CLOSE THE LID"

<img src="docs/img/en/e3-do-not-reboot.png" alt="Do not reboot" width="640">

The write started and did not finish. Keep the charger connected, do **not** restart or close the lid,
press `ESC` and run the same command again right away. After `ESC` the tool prints the last lines of its
output in the terminal: copy them if you report the failure.

If it keeps failing and the panel cannot be written at all, what remains is the method used before this
tool: moving the controller set from the old panel (if the revision matches) or from a donor Mac.

## How to tell the vendor

The tool shows the vendor it read from the panel in the **Vendor** field and preselects it on the card.
Treat that as a hint: the firmware in a new panel can be anything, and sometimes even the vendor recorded
in it is wrong. That is why the choice is yours and why the card warns you. Always go by the panel
itself, in either of the two ways below.

Choose wrong and, depending on which two vendors were mixed up, the screen stays dark or shows wrong
colours. The choice is burned in for good.

Physically the panel is the same for every generation of one size, so the photos below apply to all of
them. The generation is taken from the Mac, not from what the panel has recorded: the tool writes the
configuration of the Mac it runs on and makes it the active one. The vendor has to be one that exists
for that Mac: see [Which vendors exist for which Mac](#which-vendors-exist-for-which-mac).
Macs with the new touch screen are not covered: they do not use DP855. If your Mac's identifier is not
in that table, the tool does not apply to it.

### By the code on the panel

Scan the small square code (a Data Matrix code) on the metal part of the panel's controller board. The first three characters
give the vendor:

| First characters | Vendor |
| --- | --- |
| `FP1` | **BOE** |
| `DCN`, `F0Y`, `GMG` | **LG** |
| `FMX` | **Sharp** |

It is not a QR code; if the phone's camera does not read it, use a scanner app.

![Where the code is](docs/img/vendor/code-where.jpg)

### By the edge of the glass

Look at the bottom right corner of the panel, as you see it with the MacBook open in front of you: the
corner of the glass next to the screw tab, where the orange flex cable is bonded. The photos below are
taken through a microscope.

The rule is the same on every model:

| Vendor | What you see on the edge of the glass |
| --- | --- |
| **BOE** | a row of small square test pads |
| **LG** | no test pads; the traces run at 45° |
| **Sharp** | no test pads; the traces run straight |

#### MacBook Air 13" (M2 and newer)

BOE comes in two revisions that differ in detail; both have the square pads.

![BOE and LG glass edge](docs/img/vendor/air136-compare.jpg)

The orange flex cable at the same corner differs too: its traces are laid out the same way on both BOE
revisions and differently on LG.

![BOE and LG flex cable](docs/img/vendor/air136-flex-compare.jpg)

#### MacBook Air 15" (M2 and newer)

![BOE and LG glass edge, 15 inch](docs/img/vendor/air153-compare.jpg)

The flex cables:

![BOE and LG flex cable, 15 inch](docs/img/vendor/air153-flex-compare.jpg)

#### MacBook Pro 14" (M1 and newer)

![BOE, LG and Sharp glass corner, 14 inch](docs/img/vendor/pro142-compare.jpg)

The flex cables:

![BOE, LG and Sharp flex cable, 14 inch](docs/img/vendor/pro142-flex-compare.jpg)

#### MacBook Pro 16" (M1 and newer)

![LG and Sharp glass corner, 16 inch](docs/img/vendor/pro162-compare.jpg)

The flex cables:

![LG and Sharp flex cable, 16 inch](docs/img/vendor/pro162-flex-compare.jpg)

The older 13.3" models (MacBook Air M1, MacBook Pro 13" M1 and M2) are not pictured; the same rule
applies to them.

## Which vendors exist for which Mac

Taken from the panel firmware packages in Apple's macOS 27.3.1 image. To see your identifier, run
`sysctl -n hw.model` in Terminal.

| Mac | Model identifier | Vendors |
| --- | --- | --- |
| MacBook Air 13.3" (M1) | MacBookAir10,1 | LG, Sharp, BOE |
| MacBook Pro 13.3" (M1, M2) | MacBookPro17,1, Mac14,7 | LG, Sharp |
| MacBook Air 13.6" (M2 to M5) | Mac14,2, Mac15,12, Mac16,12, Mac17,3 | LG, BOE |
| MacBook Air 15.3" (M2 to M5) | Mac14,15, Mac15,13, Mac16,13, Mac17,4 | LG, BOE |
| MacBook Pro 14" (M1 Pro/Max, M2 Pro/Max) | MacBookPro18,3, MacBookPro18,4, Mac14,5, Mac14,9 | LG, Sharp |
| MacBook Pro 14" (M3 and newer) | Mac15,3, Mac15,6, Mac15,8, Mac15,10, Mac16,1, Mac16,6, Mac16,8, Mac17,2, Mac17,7, Mac17,9, Mac18,1 | LG, Sharp, BOE |
| MacBook Pro 16" (M1 Pro/Max and newer) | MacBookPro18,1, MacBookPro18,2, Mac14,6, Mac14,10, Mac15,7, Mac15,9, Mac15,11, Mac16,5, Mac16,7, Mac17,6, Mac17,8 | LG, Sharp |

A panel can be bound only as a vendor listed for that Mac. For example, a BOE panel for MacBook Pro 14"
can be bound on M3 and newer models, but not on M1 or M2 models: their firmware has no BOE configuration.
If the vendor of your panel is not listed for your Mac, leave the panel as it is and use it on a Mac where
it is listed.

## Portable (USB stick — offline except signing)

One-time install onto the stick (online — fetches `tconctl` and all firmware bodies):
```sh
curl -fsSL https://b1liboba.github.io/DP855 | sh -s -- --install /Volumes/<STICK>
```
Then run straight from the stick, no network (only the TSS chip-signing step needs it):
```sh
bash /Volumes/<STICK>/DP855/run.sh
```
In this mode logs/debug are written to the stick (without a stick they go to a temporary directory that is
removed on exit).

## If `tconctl` is unavailable

`tconctl` is resolved by priority: `env TCON_VENDOR_FILE` → cache → stick → **alongside the loader**
(`$APP_BASE_URL/tconctl` on the Pages base; accepted only with the SHA-256 pinned in the bundle) →
**extraction from a public IPSW**. If it isn't published
there, the tool extracts the signed `tconctl` from a public Apple IPSW automatically (restore-ramdisk; kept only for the
run, or on the stick when you use one); authenticity is checked with `codesign` (if `codesign` is unavailable the tool
refuses rather than run an unverified binary as root — override only in a trusted setup with
`TCON_ALLOW_UNVERIFIED=1`). If the whole repository is down, the portable stick above (prepared in
advance) is fully autonomous.

---

## How it works

- `index.html` — the loader (GitHub Pages): downloads the code bundle, verifies its SHA-256, unpacks
  it into a temp directory, runs it and cleans up after itself.
- `src/` — the bundle: the interface orchestrator (`tcon_dash.sh` + `ui.sh` + `i18n/`), the
  personalization engine (`tcon_flasher_av.sh`), the register-channel executor (`tconctl_fsm.sh`),
  the asset resolver (`fetch_body.sh`, `ipsw_range.pl`, `ipsw_catalog.pl`, `extract_tconctl.sh`), the maps (`data/`).
- The **third-party `tconctl`** (Apple-signed) is kept in `pages/tconctl` and published next to the loader
  on **GitHub Pages** (`$APP_BASE_URL/tconctl`). Its SHA-256 is pinned inside the bundle, so a downloaded
  file with another hash is ignored; if it is absent, the resolver extracts it from a public IPSW.
  **Firmware bodies** are not stored — they are pulled from a public Apple IPSW (Range), with a `Digest` check.
- The **IPSW URL is resolved per-Mac, not hand-pinned.** A reference version (verified on hardware)
  serves the Macs it covers — it stays downloadable from the CDN even after it leaves the catalog. For a
  newer Mac, or if the reference URL stops responding, the tool reads Apple's catalog
  (`mesu.apple.com`) and moves forward to the current build. So a new macOS cannot break the tool for
  everyone at once, and no maintainer action is needed as versions roll. All IPSW/catalog traffic is
  HTTPS on Apple domains only. Override with `TCON_IPSW_URL` (a URL, used verbatim) or `TCON_IPSW` (a
  local IPSW directory).
- The TSS ticket (signature for a specific chip) is requested online from `gs.apple.com`.

The tool collects and transmits nothing private; the only outbound request carrying device data is the
standard TSS signing request to Apple (the same as during a normal restore).

---

## Layout

```
DP855/
  index.html        loader (GitHub Pages at b1liboba.github.io/DP855; change BASE only if you fork)
  build.sh          build: bundle.tar.gz + pin its SHA-256 into index.html; copies pages/tconctl
  pages/tconctl     the Apple-signed tconctl that is published next to the loader
  src/              the bundle (the code the client receives)
    run.sh              runner: preflight + resolve tconctl + launch the interface
    lib.sh              shared helpers (verify_tconctl, resolve, Img4 slicing)
    tcon_dash.sh        full-screen interface (CHECK → vendor → work → READY)
    ui.sh               i18n + environment detectors
    i18n/{en,ru}        interface strings (a translation = one more file)
    tcon_flasher_av.sh  personalization engine
    tconctl_fsm.sh      register channel over Apple tconctl (no AMFI-off)
    fetch_body.sh       fetch the firmware body from the IPSW (Range)
    ipsw_range.pl       partial ZIP64 IPSW reads over HTTP Range
    ipsw_catalog.pl     resolve the IPSW URL for a Mac model (Apple mesu catalog)
    extract_tconctl.sh  extract tconctl from the IPSW (fallback)
    b64.pl              base64 without external modules
    data/               maps device-id → X-package/vendor, digest; tconctl.sha256 (pin of pages/tconctl)
  Makefile            developer targets: test / build / clean
  test/               self-contained test suite (make test) + fakes/
  MANUAL_CHECKLIST.md  manual hardware/recoveryOS checks (not automatable)
  docs/img/           screenshots and photos for this README
  .github/workflows/  pages.yml runs make test, then publishes to GitHub Pages
```

## Tests

```sh
make test     # self-contained: no secrets, no network, no hardware
```
See `MANUAL_CHECKLIST.md` for the hardware/recoveryOS checks that cannot be automated. `make test`
also runs on every push to `main`, before publishing (`.github/workflows/pages.yml`): if it fails,
nothing is published.

## Publishing (for the maintainer)

Publishing is automatic. Every push to `main` runs `.github/workflows/pages.yml`: it runs the tests,
builds, and publishes three files to **GitHub Pages**: `index.html` (the loader with the bundle's SHA-256
stamped in), `bundle.tar.gz` and `tconctl`.

One-time setup: in the repository settings, **Pages → Source → GitHub Actions**.

1. The loader already targets `b1liboba.github.io/DP855` — change `BASE` in `index.html` only if you fork to another account.
2. `pages/tconctl` is the Apple-signed binary that gets published; its SHA-256 is pinned in
   `src/data/tconctl.sha256`. The build stops if the two differ, and the tool ignores a downloaded `tconctl`
   with another hash. To replace the binary, change both in one commit. Without `pages/tconctl` nothing is
   published there and the tool extracts `tconctl` from a public IPSW.
3. To build by hand: `sh build.sh` → `_staging/` with the same files.
4. For local debugging: serve `_staging/` with any static server and
   `curl -fsSL http://<host>/ | APP_BASE_URL=http://<host> sh`.

## Support the project

If the tool saved you a panel, you can thank the author:

- **PayPal:** <https://www.paypal.me/biliboba>
- **USDT, Tron network (TRC20) only:** `TPvG9m3fX3V3FAz5pwcv6vQfHySFF9Rwkn`
- **T-Bank card (Russia):** `5536 9140 2764 7399`

## License

Copyright (C) 2026 Vladislav Chuenko (b1liboba). Licensed under the GNU GPL, version 3 or later — see `LICENSE`.
Additional terms (attribution must be preserved, modified versions must be marked) — see `NOTICE`.
Apple's `tconctl` and the firmware images are **not** part of this program and are **not** covered by this
license; they belong to Apple Inc.
