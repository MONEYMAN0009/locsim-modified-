# Project identity and app ownership

## What we are building

This repository, [MONEYMAN0009/locsim-modified-](https://github.com/MONEYMAN0009/locsim-modified-), is the development home for our own iPhone app. It uses the open-source location-simulation code from [Rockykln/locsim](https://github.com/Rockykln/locsim) as a starting point, then carries our own implementation work: routing policy, Go WireGuard socket-TUN bridge, profile import/keychain handling, onboarding, browser simulator and project documentation.

The original developer's TestFlight app is not our product, is not a runtime dependency, and is not a substitute for a build from this repository. It may be used only as historical/reference material when understanding the inherited source behavior.

The upstream MIT license and required copyright notices must remain with the source. Our changes are developed and maintained in this repository.

## Our app identifiers

The fork uses this independent identifier namespace:

| Component | Identifier |
| --- | --- |
| iOS app | `com.moneyman0009.locsim` |
| Packet-tunnel extension | `com.moneyman0009.locsim.tunnel` |
| Widgets extension | `com.moneyman0009.locsim.widgets` |
| App Group | `group.com.moneyman0009.locsim` |

These identifiers are set in `project.yml`, the entitlement files, `LiveActivity/WidgetSnapshot.swift`, `Shared/WireGuardProfileKeychain.swift` and the pairing scripts. The pairing scripts upload the pairing file to the app bundle ID used by this fork.

The bundle identifiers and App Group are source settings only. Before a signed iPhone build can be installed, they must be registered under our own Apple Developer team and the required Network Extension/App Group capabilities must be enabled. Availability of the identifier string alone does not grant those capabilities.

## Current install limitation

The project currently has unsigned iOS build validation and automated logic tests. An unsigned CI build cannot be installed as an app on the iPhone. The combined packet-tunnel app also needs Apple's Network Extension entitlement and a real-device test with a valid WireGuard profile.

The project owner is working from Windows and does not currently have a Mac or paid Apple Developer membership. We can continue source development, Linux/Go testing, Swift package tests and static-site work at no cost. A signed iOS installation is blocked until the Apple signing requirements are available.

## Keep these boundaries clear

- The browser Project Lab is an educational simulator, not a VPN client.
- The Go bridge is an isolated prototype until connected to the Swift packet dispatcher and provider lifecycle.
- Profile parsing and Keychain code do not prove a real VPN handshake.
- The Windows hotspot gateway is an experiment and remains untested on the project owner's PC.
- The earlier iPhone IKEv2 coexistence attempt failed on the tested device; do not make it the recommended route.
