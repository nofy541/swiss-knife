# AirCard compatibility matrix

| Feature | iOS 27.0 `24A437` | iOS 27.0.1 `24A446` | iOS 27.3+ |
| --- | --- | --- | --- |
| Wallet skins | Experimental UI, preflight and local PNG/PDF staging | Experimental UI, preflight and local PNG/PDF staging | Disabled by build gate |
| Passcode themes | Swiss Knife implementation | Swiss Knife implementation | Swiss Knife implementation, independently gated |
| `.tendies` wallpapers | Swiss Knife PosterBoard implementation | Swiss Knife PosterBoard implementation | Swiss Knife PosterBoard implementation |
| Airlift/pairing | Existing Swiss Knife implementation | Existing Swiss Knife implementation | No AirCard Wallet claim |

Wallet skins are limited to the two AirCard README build identifiers. The module validates the device version, pairing file, selected Airlift engine, file type, image payload and size before atomically staging a local copy. It does not write private Wallet paths because Apple provides no public API for that operation and the upstream path contract is not established for iOS 27.3.

The staging directory is inside the app container. Removing an item deletes only that local staged file. A failed import leaves no partial file because the temporary file is moved atomically after validation.

Upstream reference: [mak5er/AirCard-iOS](https://github.com/mak5er/AirCard-iOS). The version/build gate is deliberately stricter than the repository-wide Airlift range.
