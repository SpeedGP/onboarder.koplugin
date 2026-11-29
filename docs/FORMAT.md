> Copied from the Kindle crypto kit. Onboarder uses the same format with its own labels:
> `onboarder/v1/check`, `onboarder/v1/pin`, `onboarder/v1/token`, `onboarder/v1/bundle`,
> check text `onboarder key check`, keyinfo `format = "onboarder"`. Files live under a folder
> (default `onboarder/`): `onboarder/keyinfo.json` and `onboarder/items/<random>.json`.

# Data format (version 1)

Written by the Chrome extension (`extension/lib/crypto.js`, `lib/item.js`),
read by the Kindle plugin (`kindleinbox.koplugin/ki/keys.lua`, `ki/inbox.lua`).
`tools/make-vectors.mjs` produces test data from the extension's code that the
Lua tests must decrypt, which keeps the two sides in step.

## Files in the repo

```
inbox/keyinfo.json            how to turn the passphrase into the key
inbox/items/<32 hex>.json     one encrypted item each (random name)
```

Commit messages are always "Add item". Neither the file names nor the commits
say anything about the content.

## Envelope

```json
{ "v": 1, "iv": "<base64, 12 bytes>", "ct": "<base64: ciphertext then 16-byte tag>" }
```

The cipher is AES-256-GCM with a fresh random IV for every envelope. The
additional authenticated data (AAD) says what the envelope is for, so one
kind can't be passed off as another:

| Use | AAD |
|---|---|
| item | `kindleinbox/v1/item` |
| keyinfo check | `kindleinbox/v1/check` |
| PIN-wrapped key (Kindle only) | `kindleinbox/v1/pin` |

## keyinfo.json

```json
{
  "format": "kindleinbox", "v": 1,
  "kdf": "pbkdf2-sha256", "iterations": 600000,
  "salt": "<base64, 16 bytes>",
  "check": <envelope of "kindleinbox key check">
}
```

The key is PBKDF2-HMAC-SHA256(passphrase as UTF-8, salt, iterations), 32
bytes. A passphrase is right when `check` decrypts to the expected text.

## Item (the plaintext inside an item envelope)

```json
{
  "v": 1,
  "id": "<same 32 hex as the file name>",
  "type": "message" | "chat",
  "chat": { "id": "<claude.ai conversation id or null>", "title": "…", "url": "…" },
  "sent_at": "2026-11-18T10:00:00.000Z",
  "sent_label": "Wed 18 Nov, 10:00",
  "markdown": "…",
  "html": "…"
}
```

- `message` is one Claude reply. `chat` is a whole conversation, with **You**
  and **Claude** labels.
- `html` is rendered from `markdown` by the extension (GFM). Raw HTML in the
  markdown is escaped, not passed through. The Kindle falls back to
  converting `markdown` itself if `html` is missing.
- The Kindle groups items by `chat.id`, oldest first. A `chat` item replaces
  the items of that chat that came before it.

## On the Kindle

`koreader/kindleinbox/` holds `state.json` (settings, the read-only token, a
copy of keyinfo, the PIN-wrapped key, the failed-PIN count, read/unread per
item) and `items/` (the envelopes exactly as downloaded).

The PIN-wrapped key:

```json
{ "v": 1, "iterations": 100000, "salt": "<base64>", "key": <envelope of the 32-byte key> }
```

Its key is PBKDF2-HMAC-SHA256(PIN, salt, iterations). Five wrong PINs delete
it.
