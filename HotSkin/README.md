# HotSkin

Custom Apple Wallet card artwork on iPhone, without a jailbreak and without a computer
in the loop: pick a folder once, pick a card, hand it a photo — the app rewrites that
card's artwork on the device.

It rewrites Apple Wallet card artwork on the device.

It is a port of the Wallet-skin part of [AirCard-iOS](https://github.com/mak5er/AirCard-iOS)
from the `airlift` pairing/tunnel exploit to [hotd0g](https://github.com/lostfnm/hotd0g),
the `siriactionsd` + `PhotosFileProvider` sandbox escape. No pairing file, no
LocalDevVPN, no Rust FFI layer, no host machine.

Tested on iOS 27.x. hotd0g covers iOS 15.0–27.3 (RC).

## What is here

| Path | What it is |
|---|---|
| `HotSkin/` | The iOS app. SwiftUI UI, Objective-C transport, vendored hotd0g shim. |
| `wallet-skins/` | Fallback without an app: a Python script that builds the same skin files, plus instructions for pushing them by hand with a file manager (e.g. WQ Files). |

## How it works

Wallet renders an Apple Pay card from `cardBackgroundCombined@3x.png` and friends inside
`/private/var/mobile/Library/Passes/Cards/<card-id>.pkpass/`. Writing there is what needs
the sandbox escape.

- **Access.** `hd_direct_grant()` walks down from the deepest ancestor the process can
  `lstat` (usually `/private/var`): grant that inode through the `LocalStorage` provider's
  `fid=<inode>` namespace, `opendir` it, `readdir` to the next component, grant that one,
  and so on. No volume-wide inode sweep.
- **Extension lifetime.** Intermediate extensions are released as the walk descends, the
  target one right after the work is done — one live extension per operation, so a run
  over twenty cards never piles them up.
- **Writing.** Plain `NSFileManager`/POSIX once granted. The mode and data-protection
  class are taken from the file being replaced, because `passd` has to stay able to read it.
- **Cache.** `FrontFace` / `Preview` / `PlaceHolder` inside `<id>.cache` and `<id>.pkcache`
  are overwritten with junk, which forces Wallet to redraw from the `.pkpass`.
- **Skin files.** `cardBackgroundCombined`, `diffuse`, `background`, `strip` at `@3x`
  (1536×969) and `@2x` (1024×646), plus three PDF variants — the same set AirCard writes.
- **Themes.** A ready-made `.passthm` package (a zip of `TelephonyUI-N/…` files) can be
  imported as-is, by the in-app picker or by opening it from Files — the package's own file
  names and languages are preserved, so themes built with Cowabunga or Nugget land exactly
  as authored. The zip is read by a small built-in reader (stored + deflate, no ZIP64).
- **PosterBoard (disabled).** The "Обои" pane checks whether the
  `com.apple.PosterBoard` container is reachable — the animated wallpaper descriptors live
  in another app's container, so this decides whether `.tendies` injection is possible at
  all. Containers need the `PhotosFileProvider` traversal route, which
  `hd_container_grant()` falls back to. A `.tendies` package can be inspected without
  writing. The pane is off until that access is confirmed.
- **Keypad (implemented, disabled).** The lock screen keypad pane exists and writes
  correctly — verified on device: tiles land in `TelephonyUI-10/9` under the same names
  iOS itself uses, and read back byte for byte. iOS 27 still renders its own keypad, so
  the pane is behind `keypadEnabled = false` in `ContentView.swift`. See
  `HotSkin/README.md` for the measurements.

## Build

```bash
cd HotSkin && ./build-ipa.sh          # unsigned build/Skins.ipa
```

Or open `HotSkin/Skins.xcodeproj`, set your Team, and run on the device. A Personal Team
is enough: hotd0g needs no App Group, only an `application-identifier`, which any signing
gives it. Set your own `PRODUCT_BUNDLE_IDENTIFIER` — it ships as `com.example.hotskin`.

## Use

1. Pick a folder in **On My iPhone** once. That bookmark is the FileProvider carrier
   hotd0g forges; nothing is read from it.
2. Tap **Find cards**, tap a card, pick a photo.
3. Close Wallet from the app switcher and open it again.

## Licence

GPL-3.0-or-later. The vendored hotd0g shim is GPL-3.0 and pulls the whole project with it.
See `NOTICE.md` for attribution.
