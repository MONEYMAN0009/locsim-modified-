# LocSim Modified — independent app project

[![Build](https://github.com/MONEYMAN0009/locsim-modified-/actions/workflows/build.yml/badge.svg)](https://github.com/MONEYMAN0009/locsim-modified-/actions/workflows/build.yml)
![iOS](https://img.shields.io/badge/iOS-17.4%2B-lightgrey)
![Languages](https://img.shields.io/badge/languages-en%20%7C%20de%20%7C%20fr%20%7C%20es%20%7C%20it%20%7C%20pt--BR%20%7C%20nl-lightgrey)
[![License](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

This repository is our independent iPhone app project. It uses the open-source LocSim source code as a foundation, then adds our own routing policy, WireGuard bridge, profile onboarding and project tools.

The upstream app's TestFlight build is **not** our product and is not a runtime dependency. Development and distribution of our app happen from this repository. We retain the upstream MIT license and required copyright notices.

<p align="center">
  <picture>
    <source media="(max-width: 600px) and (prefers-color-scheme: dark)" srcset="docs/images/screenshots-dark-narrow.webp">
    <source media="(max-width: 600px)" srcset="docs/images/screenshots-light-narrow.webp">
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/screenshots-dark.webp">
    <img src="docs/images/screenshots-light.webp" alt="LocSim: map with an active simulated location, recent locations and the Live Activity on the Lock Screen" width="800">
  </picture>
</p>

<p align="center">
  <a href="#project-status">Project status</a> ·
  <a href="docs/WIREGUARD-USER-SETUP.md">WireGuard development guide</a> ·
  <a href="site/public/playground/">Project Lab</a> ·
  <a href="https://github.com/MONEYMAN0009/locsim-modified-">Our repository</a>
</p>

## Project status

**December 2026:** this is an independent fork and development project, not the original LocSim TestFlight app. The location-simulation implementation is the source foundation; our additions include the Swift IPv4/IPv6 routing policy, a Go WireGuard socket-TUN prototype, profile import/keychain handling, browser routing simulator and Windows gateway experiment.

The fork now uses its own app identifiers:
- App: `com.moneyman0009.locsim`
- Packet-tunnel extension: `com.moneyman0009.locsim.tunnel`
- Widgets extension: `com.moneyman0009.locsim.widgets`
- App Group: `group.com.moneyman0009.locsim`

These are project identifiers only. They still need to be registered and provisioned under our own Apple Developer team. The custom iOS build has not been installed or runtime-tested on a physical iPhone. The original developer's TestFlight app is not used as the app for this project.

The inherited source code is from [Rockykln/locsim](https://github.com/Rockykln/locsim), distributed under MIT. The original license and third-party notices are retained.

## Features in the open-source starting code

**Setting a location**

- Long-press the map, search for a place or enter coordinates
  (`48.8566, 2.3522`, `48,8566 2,3522`, `48°51'23.8"N 2°21'07.9"E`)
- Paste coordinates, or links from Apple Maps, Google Maps, Waze and OpenStreetMap and
  `geo:` URIs; Google's short links (`maps.app.goo.gl`) have to be opened in a browser first
- Favorites and the last five locations; with iCloud Sync turned on (off by default), the
  same favorites on every device of the Apple Account
- From outside the app: the Home Screen widget (medium size: three favorites, the most
  used or the ones chosen under Edit Widget; a tap opens LocSim and sets one), quick
  actions on the app icon (Set Last Location, the two most used favorites, Search) and,
  on iOS 18 and later, a Control Center control for the last location
- Most used: most runs of 30 minutes or more, then the longest total time; counted
  only on the device

**While a location is simulated**

- Live Activity on the Lock Screen (since when, with a Clear button) and in the Dynamic
  Island (status icon; expanded, a running timer and the Clear button); can be turned off
  in Settings
- Home Screen and Lock Screen widgets (inline, rectangular, circular) show the place;
  when LocSim may have ended, they say to open LocSim and check
- Clear Location from Control Center (iOS 18 and later) or as a quick action on the app
  icon
- Keeps the location while LocSim is in the background, also on cellular
- Sends the location again right away when iOS resets it while LocSim runs (needs
  location access)
- Siri phrases: set a favorite, clear the location. Shortcuts actions: Set Location
  to Favorite, Set Coordinates, Set Location to Place (name, address, coordinates or
  map link), Clear Location, and for automations Is Location Simulated and Get
  Simulated Location
- A notice, and in the background a notification, when the device's time zone follows
  the simulated place, with the setting that stops it
- Move Here: moves the location from the simulated place to the pin with up to two points
  a second (about 3 m apart at moderate speed, farther apart when fast), in a straight line or
  along roads by car or on foot (route from Apple Maps), at a preset or own speed. By car,
  Automatic takes the speed from the road numbers and names: motorways 120, other numbered
  roads 80, other roads 50 km/h. Each stretch goes by the instruction that leads onto it (the
  one of the step before), with the numbers read as in the country of the start, which Apple
  Maps looks up; a stretch without a number counts by its length (10 km and more as
  motorway, 4 km and more as main road), and when Apple Maps reports no highways on the
  route, no stretch counts as motorway. Pause, change the speed or end the route on the
  way; the map follows the moving point from the start, turned in the direction of travel,
  and the location button turns that on and off; the bar shows the time left and the
  arrival, the Live Activity the progress. Background location has to be on. Kilometers or
  miles under Settings > Units. Only in the app, up to 100 km and 200 km/h; after an hour
  of movement the location has to stand still for 15 minutes or be the real one for 5
  minutes. iOS gives simulated locations no speed or course (as with Xcode), so apps that
  read them see none; apps that work them out from the positions see the movement
- Favorites as a GPX file: all of them or one, through the share sheet
- Clear, or closing LocSim, restores the real location

**Under the hood**

- Its own local tunnel; no other app is needed
- Installs the Developer Disk Image when iOS has not mounted it, after asking before the
  download (about 16 MB); it can also be downloaded in advance in Settings
- Reconnects on its own after network changes
- Portrait and landscape on iPhone; on the iPhone Duo a layout for the cover screen and,
  unfolded, search and panel in a sidebar next to the map
- English, German, French, Spanish, Italian, Portuguese (Brazil) and Dutch; the language follows
  *Settings > Apps > LocSim > Language* (iOS 18 and later) or *Settings > LocSim >
  Language* (iOS 17)

## Requirements

- iPhone on iOS 17.4 or later with Developer Mode on
- iPad: runs as an iPhone app; not tested extensively
- Wi-Fi only while the connection is established (any network; internet only when
  the Developer Disk Image has to be installed). Once connected, locations can be changed
  on cellular.
- A Mac, Windows or Linux computer once, for Developer Mode and the pairing file

## Installation and device setup

There is no installable release of our fork yet. The development branch contains native app code, but a physical-iPhone install requires our own App ID and App Group registrations, the Apple Network Extension capability, valid signing/provisioning and a signed build.

The project owner currently develops on Windows without a Mac or paid Apple Developer membership. GitHub Actions can compile an unsigned build on a hosted Mac runner, but that does not produce an installable iPhone app or grant the Network Extension entitlement. Do not install the upstream LocSim TestFlight app as a substitute; it does not contain this fork's added functionality.

Once our signed build is ready, use the [project setup page](site/public/setup/index.html) and [WireGuard user guide](docs/WIREGUARD-USER-SETUP.md). The pairing scripts in this repository target our app bundle identifier, not the upstream app.

## How it works

<details>
<summary>Tunnel, pairing and location service</summary>

```
LocSim ──TCP──▶ 10.7.0.1:<port> ──LocSimTunnel──▶ remotepairingd (same iPhone)
                                                    │ RPPairing + RemoteXPC tunnel
                                                    ▼
                                      com.apple.instruments.dtservicehub
                                      (DVT LocationSimulation)
```

1. LocSim starts its packet tunnel extension, which only routes the host
   `10.7.0.1`. It swaps the source and destination of each TCP packet, so the traffic
   reaches this iPhone's own services; anything else is dropped. It has no server and no settings, and stops
   with LocSim, or by itself a few minutes after LocSim was closed (its two-minute
   timeout only counts while the iPhone is awake).
2. The tunnel is opened on the default RPPairing port 49152. If that fails, the
   port is discovered via Bonjour (`_remotepairing._tcp`), as it can differ on
   some devices.
3. [idevice](https://github.com/jkcoxson/idevice) performs pair-verify with the
   imported RPPairing file and builds the tunnel.
4. If the Developer Disk Image is missing it is installed (cryptex on iOS 26.4+,
   personalized image before).
5. The location is sent over DVT and resent periodically. iOS resets it as soon
   as the connection closes. While LocSim runs, the coarse location updates of
   *Keep Location in Background* are compared with the simulated location; a fix clearly more
   than 200 m away means iOS reset it, and LocSim sends it again.

</details>

## Troubleshooting

Errors show a code in the status line, for example LS-202. Tap it for details and
*Copy Details* for a support request; the technical log is under *Settings > Log*.
All codes and what to do are on the [support page](site/public/support/).

Questions and ideas go to [Discussions](https://github.com/MONEYMAN0009/locsim-modified-/discussions),
in any language. Bugs go to [Issues](https://github.com/MONEYMAN0009/locsim-modified-/issues).

## Privacy

No account, no analytics, no ads. The pairing file, favorites and recent locations stay
on the device, and the local tunnel sends nothing off it. Location fixes are only
compared with the simulated location and never stored. For the widgets, the app writes
the simulated place and the favorites (name and coordinate) into its App Group container
on the device, so a widget can list the most used ones or the ones chosen for it. How
often each favorite was used is counted on the device only. Only with iCloud Sync turned
on are the favorites also kept in the user's iCloud, for their other devices; LocSim
runs no server. Notifications are made on the device. LocSim only talks to Apple Maps
for map tiles, search and routes on roads, to GitHub when the Developer Disk Image has
to be downloaded, and to Apple's signing server when it is installed. Details:
[privacy policy](site/public/privacy/).

## Building

Requires Xcode 27.1 or later (its iOS 27.1 SDK lets LocSim use the whole inner screen of the iPhone Duo) and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```
curl -fLO https://github.com/jkcoxson/idevice/releases/download/v0.1.68/idevice-xcframework-v0.1.68.zip
echo "c9eccdd1942de756d746a2569d93302774ab0eff1cff314ec8118f768b3d8dc7  idevice-xcframework-v0.1.68.zip" | shasum -a 256 -c -
unzip -q idevice-xcframework-v0.1.68.zip
mkdir -p Frameworks && mv swift/IDevice.xcframework Frameworks/ && rm -rf swift idevice-xcframework-v0.1.68.zip
echo "DEVELOPMENT_TEAM = <your team id>" > Config/Local.xcconfig
xcodegen generate
open LocSim.xcodeproj
```

The team ID is the 10-character value after `OU=` in
`security find-certificate -c "Apple Development" -p | openssl x509 -noout -subject`.
`Config/Local.xcconfig` is ignored by git. Run `xcodegen generate` again after
pulling changes. The build commit is stamped into the app by a scheme pre-action
and shown under *Settings > About*. Signing needs a paid Apple Developer Program
membership: the packet tunnel extension requires the Network Extensions capability.

Our fork now uses its own app identity in `project.yml`, the App Group entitlements, `LiveActivity/WidgetSnapshot.swift`, `Shared/WireGuardProfileKeychain.swift` and the pairing scripts. Keep these identifiers aligned with the App IDs and App Group registered under our own Apple Developer team.

GitHub Actions validates the source and compiles unsigned development builds. No TestFlight release is configured for this fork. A future signed distribution path is documented in [docs/RELEASING.md](docs/RELEASING.md).

## Tests

The logic without UIKit or the device library lives in `Packages/LocSimCore` and
builds on macOS and Linux:

```
swift test --package-path Packages/LocSimCore
```

CI runs these tests on Linux; the iOS build only starts when they pass.

## Translations

Xcode builds from the String Catalogs (`*.xcstrings`). `translations/<language>.json` holds
the same texts for one language, with the English text and a comment for each, so a
language can be reviewed and corrected without Xcode:

```
python3 tools/l10n.py export              # after texts changed in Xcode
python3 tools/l10n.py import de           # shows what translations/de.json changes
python3 tools/l10n.py import de --apply   # writes it into the catalogs, then run export
python3 tools/l10n.py export --discard    # drops translations that differ in the files
python3 tools/l10n.py check               # also run by CI
```

Export writes new texts and languages and changed English texts without asking. A
translation that differs between a file and the catalogs would be lost, so `export` lists
it and writes nothing, and `check` names both ways: `import <language> --apply` and then
`export` to take the file's translation into the catalogs, or `export --discard` to keep
the catalog's, e.g. after a correction in Xcode.

Import never adds, removes or empties a text, leaves texts with plural or device
variations to Xcode, and refuses changed placeholders: each `%@` or `%lld` of the English
text has to come exactly once and with the same kind; to change their order, number them
(`%2$@ … %1$lld`).

## Project layout

```
LocSim/
  App/        App entry and lifecycle
  Intents/    Shortcuts actions and Siri phrases
  Device/     idevice bridge, port discovery, pairing and DDI storage
  Session/    Simulation state, keep-alive, search, settings, widget sync,
              quick actions, favorite use counts, routes (planning with Apple
              Maps, playback), GPX export of favorites, notifications
  Views/      SwiftUI screens, among them the route sheet and bar, What's New
              and the debug info of TestFlight builds
LocSimTunnel/ Packet tunnel extension
LocSimWidgets/ Live Activity, widgets and Control Center controls (extension)
LiveActivity/ Code shared by the app and the extension: activity attributes,
              intents, widget snapshot
Packages/     LocSimCore: parser, tunnel packets, ports, error codes, route math,
              road classes from road numbers, GPX writer, with unit tests
translations/ App texts per language, made from the String Catalogs
Config/       Shared xcconfig, local overrides are git-ignored
docs/         Release process, roadmap, TestFlight notes, README images
CHANGELOG.md  Development changes and validation history
design/       App icon, mockups, screenshots, social images
site/         Project Lab, setup, support and privacy pages (static files in public/)
tools/        Pairing file creation (macOS, Linux, Windows), screenshots,
              fetch-vendor.sh to mirror all pinned downloads into vendor/,
              pin-setup.sh to point the setup guide at a build's commit,
              l10n.py for the files in translations/
```

## Disclaimer

LocSim is a development tool. Using a simulated location may violate the terms of
other apps and services; you are responsible for how you use it. This project is
not affiliated with or endorsed by Apple.

## Acknowledgements

- [idevice](https://github.com/jkcoxson/idevice) by Jackson Coxson, MIT
- [DeveloperDiskImage](https://github.com/doronz88/DeveloperDiskImage) by doronz88
- [StosVPN](https://github.com/SideStore/StosVPN) by the SideStore Team; the local
  tunnel is based on it
- [StikDebug](https://github.com/StikDebug/StikDebug), which showed the on-device
  approach

See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) and, for the Rust crates inside
idevice, [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md).

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md), the [Code of Conduct](CODE_OF_CONDUCT.md) and
[ACCESSIBILITY.md](ACCESSIBILITY.md).

## License

[MIT](LICENSE), except the Inter font in `design/mockups/fonts/` (SIL Open Font License 1.1).
