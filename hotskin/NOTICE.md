# Third-party notices

## hotd0g — GPL-3.0-or-later

`HotSkin/Sources/Hotd0gShim.{h,m}` is derived from the hotd0g proof of concept by
Simon Münch ([@lostfnm](https://github.com/lostfnm)), <https://github.com/lostfnm/hotd0g>.
The vulnerability research, the XPC plumbing, the bookmark surgery and the provider
probes are his work. Upstream is GPL-3.0-or-later, so this file and everything linked
with it is GPL-3.0-or-later as well.

Changes made here, all additive:

- `hd_set_carrier_bookmark()` / `hd_clear_carrier()` / `hd_has_carrier()` — let the app
  supply the FileProvider carrier bookmark picked in the Files UI instead of relying on
  an iCloud Drive folder being reachable. The bookmarks are parsed and validated on entry.
- `hd_direct_grant()` — grant one path by walking down from the deepest `lstat`-able
  ancestor, one inode at a time, instead of the volume-wide inode sweep.
- `hd_release_extension()` — release a handle, so the walk does not accumulate
  extensions.
- `FPCarrier()` rewritten to use the stored carrier and to be resettable.

## AirCard-iOS — MIT

`HotSkin/Sources/SkinRenderer.swift` and the skin file list in `wallet-skins/make_skins.py`
follow the artwork pipeline of [AirCard-iOS](https://github.com/mak5er/AirCard-iOS) by
Johnny Franks (`Models.swift`, `prepareAllCardSkins`): which files Wallet wants, at which
pixel sizes, and the trick of poisoning the render cache next to the pass. The MIT licence
is compatible with the GPL-3.0 result; the code here is a reimplementation for a different
transport, not a copy.

## WQ Files — GPL-3.0-or-later

[WQ Files](https://github.com/kolbicz/WQFiles) by kolbicz was read, not copied: it is what
showed that a `siriactionsd` grant has to be released after use and that the daemon keeps
a scope for every folder it opens. The grant/release policy in `HDWallet.m` follows that
lesson. No WQ Files code is present in this repository.
