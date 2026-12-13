# Hotskins
Custom Apple Wallet card skins on iOS without jailbreak, pairing files, or VPN — powered by the hotd0g exploit.



# HotSkins 🌭💳

Customize your Apple Wallet card appearances on iOS without a jailbreak, computer, pairing files, or local VPN tunnels. 

**HotSkins** is a port of [AirCard-iOS](https://github.com/mak5er/aircard-ios) rebuilt from the ground up to use the **hotd0g** exploit instead of `airlift`, enabling direct on-device read/write access to Wallet passes.

---

## ✨ Features

- **100% On-Device:** No PC/Mac, pairing files, or LocalDevVPN required.
- **Custom Card Artwork:** Replace default card backgrounds and logos with your own images.
- **Automatic Cache Refresh:** Clears `.cache` / `.pkcache` files so Apple Wallet immediately renders your new skins.
- **Backup & Restore:** Safely revert cards back to their original stock appearance at any time.

---

## 📱 Compatibility

- **Supported Exploit:** `hotd0g` (`siriactionsd` / `PhotosFileProvider` sandbox escape)
- **iOS Versions:** Check the [hotd0g repository](#) for the exact list of supported iOS versions.
- **Installation:** Sideload via AltStore, SideStore, TrollStore, or a developer certificate.

---

## 🚀 How to Use

1. Sideload **HotSkins** onto your iOS device.
2. Open the app and trigger the **hotd0g** exploit (if required by your build).
3. Select the Apple Wallet card you want to customize.
4. Pick a custom image from your Photo Library and apply the changes.
5. Reopen **Apple Wallet** (or force-close it first) to see your new card skin.

---

## 🛠 Building from Source

1. Clone the repository:
   ```bash
   git clone https://github.com/Asdgajz/hotskins
   cd HotSkins
   ```
2. Open `HotSkins.xcodeproj` in Xcode.
3. Update the **Bundle Identifier** and select your **Development Team** under *Signing & Capabilities*.
4. Build and run on your device.

---

## 🙏 Credits & Acknowledgments

- **[mak5er](https://github.com/mak5er)** — Original `AirCard-iOS` project and UI/Wallet logic.
- **hotd0g authors** — For the `siriactionsd` / `PhotosFileProvider` exploit.
- **[kolbicz](https://github.com/kolbicz)** — Reference implementation for `hotd0g` file operations.

---

## ⚠️ Disclaimer

This tool modifies system files inside `/private/var/mobile/Library/Passes/`. Use it at your own risk. Always keep backups of your original assets, and note that removing and re-adding a card to Apple Wallet will reset its appearance to default.
