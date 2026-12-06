# iPhone Personal VPN coexistence test — observed result

> **Test outcome (December 2026): this approach failed on the project owner's iPhone.** When one VPN connected, iOS disconnected the other. Do not repeat this as the primary path. The remaining sections document the original hypothesis and experiment for historical context; they are not a claim that coexistence works.

## Why this may bypass the modified-app signing blocker

LocSim's current working TestFlight version creates its local connection through Apple's `NETunnelProviderManager` API. Its packet-tunnel provider includes only the local `10.7.0.1/32` route and excludes the default route.

Apple documents that `NETunnelProviderManager` creates custom-protocol VPN configurations, classified as regular enterprise VPN configurations. Apple also documents that a Personal VPN and one enterprise VPN can be active at the same time: the enterprise VPN takes precedence for overlapping routes, while traffic routed to the Personal VPN and not to the enterprise VPN continues through the Personal VPN.

iOS's built-in IKEv2 configuration in Settings is a Personal VPN. This provides a possible way to test internet VPN traffic and the existing LocSim TestFlight local tunnel simultaneously **without** signing or installing our modified packet-tunnel extension. See Apple's [NETunnelProviderManager documentation](https://developer.apple.com/documentation/networkextension/netunnelprovidermanager) for the coexistence and route-priority rules.

This is a different protocol from WireGuard. It can validate the user-visible combination (LocSim simulated GPS + VPN-routed internet) but does **not** validate the WireGuard Go engine or socket bridge we added to our modified app.

## Provider to try: hide.me

hide.me currently documents:
- a free plan with a limited set of free server locations;
- native manual IKEv2 setup through iOS Settings;
- the IKEv2 fields used on iPhone: alternative server address from the member area, Remote ID `hide.me`, and the account credentials.

hide.me's Free/Premium comparison lists seven free server locations. Its Windows native IKEv2 guide specifically uses the free hostname `free-nl.hide.me`, and its username-recovery instructions explicitly apply to Free and Premium accounts. Its iPhone guide separately documents the native IKEv2 Settings fields. Taken together, that is strong evidence the free service can supply IKEv2 credentials and endpoints, although hide.me does not explicitly promise that every free account can complete manual iOS setup. Treat it as a no-payment test: do not upgrade or enter payment details if the free account refuses manual setup. Turn off the Proton VPN app (and any other VPN app tunnel) first; the test here is the built-in IKEv2 profile in iPhone Settings alongside LocSim, not the provider app's Connect button.

Links:
- Free account: https://hide.me/en/free-vpn
- iOS IKEv2 manual setup: https://hide.me/en/help/setup-ios-ikev2/
- Free server locations: https://hide.me/en/help/how-to-change-hide-me-vpn-server-location/

## Steps on the iPhone

1. Create or sign in to a free hide.me account. Do not start a paid trial or upgrade.
2. Turn off the Proton VPN app or any other VPN app tunnel on the iPhone. The experiment uses a native IKEv2 Personal VPN profile, not a second custom packet-tunnel app.
3. In the hide.me member area, locate a free IKEv2 server address and your VPN username/password. The Windows IKEv2 guide gives `free-nl.hide.me` as a free-server example; only use it on iPhone if it is available as an alternative server for your account. Find your VPN username in Account Settings; hide.me says this applies to Free and Premium plans. Keep credentials private.
4. On iPhone, open **Settings → General → VPN & Device Management → VPN → Add VPN Configuration…**.
5. Choose **IKEv2**.
6. Description: `hide.me Personal VPN`.
7. Server: a free IKEv2 server address shown by your account. The Windows IKEv2 guide uses `free-nl.hide.me` as a free-server example; use it only if it is listed as available to your account.
8. Remote ID: `hide.me`.
9. Enter your hide.me VPN username from Account Settings and your password. Leave Local ID blank unless the provider shows a different account-specific value.
10. Tap Done and enable the IKEv2 connection.
11. Open Safari and check the VPN address at https://hide.me/en/check.
12. Leave IKEv2 enabled. Open the existing LocSim TestFlight app and start your normal location simulation.
13. Check iPhone VPN settings to see whether LocSim and hide.me remain active together.
14. Recheck the public IP and run DNS/IPv6 leak checks. Verify that LocSim continues updating the simulated location.
15. Do not call it a leak-free full tunnel unless IPv4, IPv6 and DNS have been checked.

## What to record

- Did native IKEv2 connect with the free account?
- Did the existing LocSim TestFlight simulation still start?
- Did iOS keep both the Personal VPN and LocSim custom tunnel connected?
- While LocSim was active, did the public IP still show the hide.me exit?
- Did DNS and IPv6 checks show the expected VPN path?

If manual IKEv2 is blocked for the free account or if one tunnel disconnects the other, turn off and remove the hide.me profile. Do not pay for the test. Use the Windows PC + WireGuard hotspot experiment as the fallback.

## What this does and does not prove

Success demonstrates that the existing TestFlight app's local location-simulation tunnel can coexist with a native IKEv2 Personal VPN on the iPhone. It does not show that WireGuard Go runs inside LocSim or that the modified single-provider WireGuard integration works. That still needs a properly signed build with Apple's Network Extension entitlement and a direct device test.
