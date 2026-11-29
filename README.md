# Onboarder

A KOReader plugin for Wavemark client walkthroughs and onboarding, built for
the Kindle Scribe and its pen. Every field is handwritten. Nothing is typed,
autocorrected or converted to text on the device.

**Status: first draft.** The logic has been tested off-device. The screens
and pen input have not run on a Kindle yet. See "Test first" below.

## Install

1. Copy the `onboarder.koplugin` folder to `koreader/plugins/` on the Kindle.
2. Restart KOReader.
3. Open it from the top menu: **Tools > Onboarder**. You can also assign
   "Open Onboarder" to a gesture in Settings > Taps and gestures > Gesture manager.

Use Onboarder and other pen plugins (Ink Away, pencil.koplugin) one at a
time. They share KOReader's pen input.

## Layout

- **Phases:** Walkthrough, Onboarding, Hardening (the switch at the top).
- **Tabs:** one per section, each with a progress icon:
  - empty square = not started
  - half-filled = in progress
  - checked = done
- **Header:** Pen, Eraser, Undo, and Refresh (a full flash refresh that clears ghosting).
- **Footer:** Mark section done, the Saved time, Export, and Sync (once encryption is added).
- **Repeating sections:** Printers, Switches, Servers and NAS have
  `‹ Printer 2 of 3 ›` and `+ Add printer`.
- **Photo tags:** shown on each section, for example `ACME-PRN02`. Name your phone
  photos with these.
- **Diagram:** a dotted page with a symbol key. Tap a symbol, then tap the page to
  stamp it, or just draw. Supports multiple pages.
- **Notes:** a big lined page, with multiple pages. Every form tab also has its own
  notes area.

Everything saves the moment the pen lifts or an option is tapped, so you can
switch tabs, phases and screens freely.

## Screen refreshes

E-ink only updates what the app tells it to. Onboarder uses:

| When | Refresh |
|---|---|
| Pen moving | fast (A2), only the few pixels just drawn |
| Pen lifted | clean "ui" refresh of that box |
| Tap an option or checkbox | "ui" refresh of the screen |
| Switch tab, phase, item or page | flashing refresh (clears ghosting) |
| Refresh button, closing a screen | full flash |

## Export

**Export** writes `koreader/onboarder/exports/<client>-<date>/` with these files:

- `summary.md`: every phase, section and field, with handwriting as images
- `data.json`: the same data, including diagram symbol names and positions
  (used to redraw the diagram in Visio or draw.io)
- `ink/*.png`: one image per handwritten box or page

## Encrypted sync (not switched on yet)

`ob/sync.lua` uploads an encrypted bundle to a private GitHub repo, using the
encryption from kindleinbox.koplugin. The steps to switch it on are at the
top of that file:

1. Copy `crypto.lua`, `b64.lua`, `keys.lua` and `pinpad.lua` into `ob/`.
2. Change their `ki/` requires to `ob/`.
3. Change the labels to `onboarder/v1/...`.
4. Add `koreader/onboarder-setup.json` with the repo, branch, token and passphrase.
   The repo must already contain a `keyinfo.json` for that passphrase.

Notes:

- Local data on the Kindle is not encrypted. Only the upload is.
- The app never stores passwords. Logins go in the runbook, and the app only
  has "received" checkboxes for them.

## Changing the checklist

Edit `ob/checklist.lua`. The field types are described at the top of that
file. The Hardening phase has placeholder script rows; replace them with the
HSSW script names.

## Data on the Kindle

```
koreader/onboarder/clients/<client>/client.lua     choices, checks, progress
koreader/onboarder/clients/<client>/ink/*.lua      handwriting strokes
koreader/onboarder/exports/                        exports
koreader/onboarder/trash/                          deleted clients
```

## Test first

These depend on how KOReader reports the Scribe's pen and haven't been tried
on a device:

- Strokes follow the pen smoothly. Each move arrives as a `pan` gesture.
- A quick flick draws a line, not a gap. It arrives as a `swipe`.
- Your palm resting on the screen doesn't draw. KOReader 2026.07+ has palm
  rejection; this draft doesn't do any of its own.
- Tall sections fit on the screen. The notes area shrinks to fit, but
  very long tabs could run off the bottom.

If anything misbehaves, the KOReader log (`koreader/crash.log`) has the error.
