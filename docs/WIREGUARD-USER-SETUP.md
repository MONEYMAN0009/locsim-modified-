# Using the experimental LocSim + WireGuard build

This guide describes the experimental implementation in our independent fork, `MONEYMAN0009/locsim-modified-`. We use the open-source LocSim source as a starting point, then build and maintain our own app and extensions here. The original developer's TestFlight build is not used as our app or as a dependency. The app and extension build unsigned in GitHub Actions, but the combined tunnel has **not** been installed or runtime-tested on a physical iPhone.

## What this feature is meant to do

LocSim remains responsible for communicating with the iPhone's developer services and applying the simulated GPS location. The same iOS packet-tunnel provider can also run WireGuard. The provider reserves the local LocSim peer before it applies the WireGuard AllowedIPs routes.

GPS location and internet IP address are separate things:

- LocSim changes the location used by supported developer/location services.
- WireGuard routes network traffic through the server in your WireGuard profile.

The repository does not provide a VPN server, VPN subscription, endpoint, or profile. You need a valid WireGuard `.conf` from a server/provider that you are authorized to use.

## No-subscription test option: Proton VPN Free

Proton's current support documentation describes downloading a standard WireGuard `.conf` from **Downloads → WireGuard configuration**. It says free-plan accounts can generate a configuration, with VPN Accelerator as the only VPN option available on that plan. Server availability and plan limits remain controlled by Proton.

1. Create a free Proton VPN account at [protonvpn.com/free-vpn](https://protonvpn.com/free-vpn).
2. Sign in to [account.protonvpn.com/downloads](https://account.protonvpn.com/downloads).
3. Choose **WireGuard configuration**, create a configuration, and download the `.conf` file.
4. Keep that file private. It contains the private key for your account's VPN configuration.
5. Once our own correctly signed fork build is available, open **Settings → VPN → WireGuard VPN → Set Up a Free VPN**, follow the guide, then return and import the file.

The in-app help only links to Proton and explains the manual steps. It does not ask for Proton credentials, log in to Proton, download profiles on the user's behalf, or provide a shared profile. Each user must create their own configuration. Do not share, publish, or commit the `.conf` file.

A parser test uses a synthetic provider-style profile with dummy keys and a documentation-only endpoint. This validates the expected standard format; it is **not** a live Proton account configuration or a completed handshake test.

## Routing Demo Mode

The in-app **Explore Routing Demo** screen runs fixed synthetic IPv4 and IPv6 packets through the same pure `TunnelPacketRoutingPolicy` used by the packet-tunnel provider. It demonstrates LocSim reserved-peer priority, full-tunnel selection, split-tunnel inclusion/exclusion, and fail-closed handling for unexpected LocSim-peer traffic.

Demo Mode starts no VPN, sends no packets, does not change GPS or public IP, and does not verify iOS Network Extension behavior. It is an educational logic demonstration only.

## Before attempting a phone install

A real iPhone test needs all of the following:

1. A signed LocSim app and packet-tunnel extension built for your own Apple developer team.
2. The `packet-tunnel-provider` value in the Network Extensions entitlement enabled for the app ID, with matching provisioning for the app and extension.
3. Bundle identifiers and the app-group identifier set to values registered to that Apple team. The fork now uses `com.moneyman0009.locsim`, `com.moneyman0009.locsim.tunnel`, `com.moneyman0009.locsim.widgets` and `group.com.moneyman0009.locsim`. These identifiers must be registered with the project owner's Apple Developer team before signing.
4. A physical iPhone and a valid WireGuard profile/server.

Apple documents that `NEPacketTunnelProvider` requires the `com.apple.developer.networking.networkextension` entitlement and that the entitlement must be enabled for the App ID. An unsigned CI build cannot supply this entitlement or create a signed installable app.

The current project owner has a Windows PC, no Mac and no paid Apple Developer membership. GitHub Actions can compile an unsigned build on a hosted Mac runner, but it cannot grant the entitlement or replace device testing. This work is intended to become our own installable app. There is currently no signed installable build of this fork.

## Profile import flow in the app

Once you have a correctly signed build containing the new Settings screen:

1. Save your WireGuard `.conf` file in the iPhone Files app.
2. Open our app and go to **Settings → VPN → WireGuard VPN**.
3. Choose **Import WireGuard Profile** and select the `.conf` file.
4. Review the profile confirmation. Adding the configuration may replace another active VPN.
5. Approve the iOS VPN configuration prompt.
6. Disconnect Proton VPN or any other active VPN before testing. iOS supports one active VPN connection at a time.
7. Stop an existing LocSim simulation and start it again so the packet-tunnel provider loads the new profile.
8. Confirm the WireGuard server reports a handshake and that traffic exits through the expected VPN endpoint while LocSim continues to update the simulated location.

To return our app to location-simulation-only behavior, open the same Settings page and remove the WireGuard profile. Stop and restart our app. With no WireGuard profile installed, the provider uses the local-only route behavior.

## Profile values currently supported

Interface values:

- `PrivateKey`
- `Address`
- `DNS`
- `MTU`
- `ListenPort`
- `FwMark`

Peer values:

- `PublicKey`
- `PresharedKey`
- `Endpoint`
- `AllowedIPs`
- `PersistentKeepalive`

The importer supports multiple peers, comma-separated address lists, IPv4/IPv6 CIDRs and bracketed IPv6 endpoints. It rejects unsupported directives such as `PreUp`, `PostUp`, `PreDown`, `PostDown` and `SaveConfig` rather than silently ignoring them.

Additional constraints:

- DNS entries must be numeric IPv4/IPv6 addresses.
- Every configured DNS server must be covered by at least one AllowedIPs route, because DNS is configured to use the tunnel.
- An IPv6 AllowedIPs route requires an IPv6 interface Address.
- Endpoint hostnames are resolved when the profile is imported. Re-import if the hostname later changes its IP address.
- The importer has a 64 KiB size limit.

## Safety

- Never commit your `.conf` file, private key, preshared key, pairing files, device identifiers, certificates or provisioning profiles.
- Do not send WireGuard secrets to GitHub issues, Copilot, chat or diagnostic logs.
- The private WireGuard UAPI data is stored in a shared Keychain item; iOS VPN preferences store only its persistent reference and non-secret route metadata.
- If the VPN fails to start, remove the profile and restart our app to return to the local-only behavior.

## What has and has not been verified

Automated CI currently verifies:

- 124 Swift package tests, with 0 failures (including synthetic routing-demo cases and a provider-style profile-format fixture).
- Go formatting, race-enabled Go tests, vet and host archive build.
- Unsigned iOS arm64 Go archive build.
- Full unsigned Xcode build/link of the LocSim app and packet-tunnel extension.
- Bundle structure for both app extensions, privacy manifests and localizations.

Not yet verified on a physical iPhone:

- Apple entitlement/provisioning and app installation.
- WireGuard handshake with a live endpoint.
- Actual full-tunnel and split-tunnel traffic, DNS, IPv4/IPv6 and MTU.
- Simultaneous real VPN traffic and LocSim GPS simulation over time, including background/resume and network changes.

This branch is therefore ready for signed-device validation, not for claiming a proven daily-use combined VPN yet.
