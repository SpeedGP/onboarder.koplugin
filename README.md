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

## Screen

- **Hide tabs** (header) hides the phase and section tabs, on every page,
  to give the writing area more room. The header still shows where you are.
- **Long sections** are split into pages ("‹ Page 1 of 3 ›"), each with its
  own notes area.
- **Progress circles:** empty = not started, half = in progress, filled =
  done. Squares are checkboxes and marks.
- **Icons:** each phase has its own icon. Onboarder also adds an icon to
  KOReader's top menu bar, which opens it in one tap (turn it off in
  Tools > Onboarder).

## Pen and palm

On KOReader 2026.07+ with a pen (Kindle Scribe), Onboarder reads the pen
directly instead of through KOReader's gestures, so strokes start the
moment the pen touches:

- The box the pen lands in owns the stroke. Leaving the box pauses the
  stroke, and it resumes if the pen comes back.
- Palms are ignored, and once the pen has been used, fingers no longer
  write in boxes. Fingers and the pen still tap buttons and tabs.
- Finger and palm taps are ignored while the pen is in use (for about a
  second after the pen was last near the screen). **Pen only** (header)
  ignores fingers entirely; the pen still taps everything.
- Touches nothing in Onboarder handles are swallowed, so a palm can't reach
  the screens underneath.
- The pen's eraser end erases.

Pen/palm classification is `ob/stylus.lua`, from
[Ink Away](https://github.com/EmirErtorer/ink-away.koplugin) (MIT).

## Lock and encryption

Everything Onboarder saves on the Kindle is encrypted (AES-256-GCM) with
the master key from your passphrase. That covers each client's details and
every handwritten box. Folder and file names are random, so they don't
reveal clients. The first time you open Onboarder it runs setup (see
Encrypted sync); after that, opening it asks for the PIN. Closing it, or
putting the Kindle to sleep, locks it: the screens close, the key is
forgotten and the display is cleared of client details.

Clients saved by an earlier, unencrypted version are encrypted on the first
unlock, and the plain copies are overwritten and deleted.

The exception is **Export**: it writes plain files to
`koreader/onboarder/exports/` on purpose, for copying off the Kindle.
Delete them once you've copied them. **Sync** doesn't use that folder: it
builds the upload in memory.

## Layout

- **Phases:** Walkthrough, Onboarding, Hardening (the switch at the top).
- **Tabs:** one per section, each with a progress icon:
  - empty square = not started
  - half-filled = in progress
  - checked = done
- **Header:** Pen, Eraser, Undo, and Refresh (a full flash refresh that clears ghosting).
- **Footer:** Mark section done, the Saved time, Export and Sync.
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

## Encrypted sync

**Sync** (footer) uploads an encrypted copy of the export to a folder
(`onboarder/` by default) in a private GitHub repo. One private repo can hold
every project's data, each app in its own folder with its own `keyinfo.json`
(e.g. `inbox/` for Kindle Inbox, `onboarder/` for this). The encryption is the Kindle crypto kit from Kindle Inbox: `ob/crypto`,
`b64`, `keys`, `pinpad`, `github` and `setupfile`. They're relabelled
`onboarder/v1/...`, so Onboarder and Kindle Inbox data can never be mixed up.

- **Passphrase:** turned into the master key at setup and never stored.
- **PIN:** the master key is kept on the Kindle wrapped with a 6-digit PIN.
  Five wrong PINs erase it, and then the passphrase unlocks again.
- **GitHub token:** stored sealed with the master key.
- **Each Sync:** creates one sealed bundle at `onboarder/items/<random>.json` with the
  commit message "Add item". The bundle holds summary.md, data.json and the PNGs.
- **Sleep:** putting the Kindle to sleep forgets the unlocked key.

### Setup (once)

1. Use your private project-data repo (or create one; it can be empty).
2. Make a fine-grained token with **Contents: Read and write**, limited to that
   one repo. Give Onboarder its own token rather than sharing one between apps,
   so a lost Kindle can be cut off without touching the others.
3. Copy `koreader/onboarder-setup.txt` to the Kindle over USB:

   ```
   repo = owner/project-data
   folder = onboarder
   token = github_pat_...
   passphrase = four or five random words
   ```

4. Tap **Sync**. If the folder has no `keyinfo.json` yet, Onboarder offers to
   create it from the passphrase (this takes a few seconds). Choose a PIN.
   The setup file is then overwritten and deleted.

Keep the passphrase somewhere safe. Without it the data can't be decrypted.
Use a different passphrase for each app's folder.

### Decrypting on a computer

```
git clone <data repo> data-repo
node tools/decrypt.mjs data-repo/onboarder out
```

Needs Node 20+. It asks for the passphrase and writes each bundle to
`out/<client>-<date>/`.

### Limits

- Exports in `koreader/onboarder/exports/` are plain files. Everything else
  on the Kindle is encrypted. The app never holds passwords: logins go in
  the runbook, and the app only has "received" checkboxes for them.
- A 6-digit PIN only stops someone who picks up the Kindle. Someone who
  copies the folder off it over USB can try every PIN. The passphrase is
  what protects GitHub, so make it long.
- Client data in a GitHub repo: check this fits your MSP's data policies.

## Changing the checklists

Each phase is a JSON file in `checklists/` (`walkthrough.json`,
`onboarding.json`, `hardening.json`; `index.json` sets their order). To
change one, copy it to `koreader/onboarder/checklists/` on the Kindle and
edit the copy: it's used instead of the built-in file and survives plugin
updates. If your copy has a mistake, Onboarder uses the built-in one and
says why on the start screen.

- **Field types:** `ink` (handwritten box), `choice` (tap one option), `check`
  (checkbox), `mark` (tap to cycle done ✓ / not applicable – / problem !),
  `header`, `help`. A `detail` adds smaller text under a check or mark.
- **Widths:** `w` is the share of the row: `1`, `"1/2"`, `"1/3"`, `"1/4"`,
  `"2/3"`, `"3/4"`.
- **Sections:** `tag` sets the photo tag prefix, `repeat` names a repeating item
  ("+ Add closet"), and `kind` is `form`, `diagram` or `notes`.
- **Never change an existing `id`:** saved answers are stored under it.

The `hardening.json` in this repo is a short generic example. Keep your own
hardening checklist private (for example in your private data repo) and copy
it to `koreader/onboarder/checklists/hardening.json` on the Kindle.

## Testing

```
pip install lupa
python3 spec/run.py
```

This runs the client list and every tab of every phase through KOReader's
real layout and gesture code (fetched on first run), with text and the
screen buffer stubbed. It simulates pen strokes, taps, the eraser, undo,
diagram stamps and export, and fails on anything drawn off-screen.

## Data on the Kindle

```
koreader/onboarder/clients/<random id>/client.json   choices, checks, progress (encrypted)
koreader/onboarder/clients/<random id>/ink/*.json    handwriting strokes (encrypted)
koreader/onboarder/trash/                            deleted clients (still encrypted)
koreader/onboarder/exports/                          Export output (plain, for copying off)
koreader/onboarder/sync.lua                          PIN-wrapped key, sealed token
```

## Test first

These depend on how KOReader reports the Scribe's pen and haven't been tried
on a device:

- Pen strokes feel smooth, and short strokes (digits) draw from the first touch.
- A resting palm never marks a box.
- Tall sections fit on the screen. The notes area shrinks to fit, but
  very long tabs could run off the bottom.

If anything misbehaves, the KOReader log (`koreader/crash.log`) has the error.
