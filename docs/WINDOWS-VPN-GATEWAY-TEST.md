# Zero-cost Windows VPN gateway test for LocSim

**Purpose:** check whether the existing LocSim TestFlight app can continue simulating the iPhone's location while the iPhone's ordinary internet traffic exits through a WireGuard VPN running on the Windows PC.

This is a **separate-device gateway workaround**, not the experimental single-provider iOS integration. WireGuard runs on Windows; the iPhone only joins the Windows hotspot. It can validate the user-visible outcome without installing our modified Network Extension, but it cannot validate the custom Go bridge inside iOS.

## Why this is worth trying

- Proton documents generating personal WireGuard configuration files and importing them into the official WireGuard Windows client. Free accounts can generate configs, although the free plan only offers VPN Accelerator among the optional VPN features.
- Windows supports sharing an internet connection through Mobile Hotspot and the classic Internet Connection Sharing adapter controls.
- Windows ICS can use a public interface and a private hotspot interface. In this experiment, the public interface would be the WireGuard tunnel adapter, and the private interface would be the Wi-Fi Direct hotspot adapter.

**Important limitation:** Proton's own VPN-sharing guide describes a different supported arrangement using its app with OpenVPN, and says its built-in sharing option requires a paid plan. The manual WireGuard client plus Windows ICS method below is a generic Windows networking experiment, not a Proton-supported free-plan hotspot feature. It may not work on every Windows PC or adapter/driver combination.

## Before beginning

You need:
1. Windows 10/11 with a Wi-Fi adapter that supports Mobile Hotspot.
2. Internet access on the PC (Ethernet is ideal if available; Wi-Fi may also work depending on the adapter).
3. The already-working LocSim TestFlight app and pairing setup on the iPhone.
4. A personal WireGuard configuration file from a provider or server you are allowed to use.

Do not send anyone your configuration file, private key, preshared key, Windows hotspot password or pairing file. Do not upload them to GitHub.

## Part A — Verify WireGuard on the PC first

1. Create your personal WireGuard configuration through your provider's account. For Proton, sign in at https://account.protonvpn.com/downloads, choose WireGuard configuration, create the profile and download the file.
2. Install the official WireGuard for Windows client from https://www.wireguard.com/install/.
3. Open WireGuard and choose **Import Tunnel(s) from File**.
4. Select your configuration file, then choose **Activate**.
5. On the PC, open your provider's public-IP checker. Confirm that the PC shows the VPN exit address/location rather than your normal ISP address.

If the PC itself does not browse successfully through WireGuard, stop here and fix that first. Do not continue with hotspot sharing.

For a full-tunnel profile, check the profile has the routes expected by the provider. Common default routes are 0.0.0.0/0 for IPv4 and ::/0 for IPv6. Do not edit keys or guess at route settings.

## Part B — Create the Windows hotspot

1. Open **Settings → Network & internet → Mobile hotspot**.
2. Open **Properties → Edit** and create a temporary network name and a strong password.
3. Choose **Share over → Wi-Fi**.
4. Turn Mobile Hotspot on. Windows should expose a Microsoft Wi-Fi Direct / hotspot virtual adapter in Network Connections.

## Part C — Try sharing from the WireGuard adapter

1. Keep the WireGuard tunnel active.
2. Press **Windows + R**, type ncpa.cpl, and press Enter.
3. Find the virtual adapter created for the active WireGuard tunnel. It may be named after the tunnel or appear as a WireGuard/Wintun adapter. Do not choose the physical Ethernet or home Wi-Fi adapter.
4. Find the hotspot/private adapter. Windows commonly labels it as a Microsoft Wi-Fi Direct Virtual Adapter or Local Area Connection* with a number.
5. If Mobile Hotspot has already enabled Sharing on the physical internet adapter, open that physical adapter's **Properties → Sharing** and turn its sharing checkbox off first.
6. Right-click the WireGuard tunnel adapter → **Properties → Sharing**.
7. Check **Allow other network users to connect through this computer's Internet connection**.
8. Under **Home networking connection**, select the hotspot/private adapter from step 4, then choose OK.

Some Windows installations expose the WireGuard adapter directly in the Mobile Hotspot page's **Share my internet connection from** list. If it is listed, selecting it there and enabling the hotspot may be enough; still verify the public IP from the iPhone.

If there is no Sharing tab, the WireGuard adapter is not listed, Windows rejects the choice, or the PC loses connectivity, undo any Sharing checkbox you changed and stop. Do not run registry scripts, unknown VPN-sharing executables or commands from random sites.

## Part D — Test from the iPhone

1. On the iPhone, open **Settings → Wi-Fi** and connect to the Windows hotspot.
2. Open Safari and visit https://protonvpn.com/what-is-my-ip-address. Compare the result to the VPN IP shown on the PC. The iPhone should show the VPN exit address/location if the gateway is routing correctly.
3. Run a DNS leak check, for example https://dnsleaktest.com/. Check IPv6 separately too. An IP-address match alone is not proof that DNS and IPv6 are routed safely.
4. Leave the iPhone connected to the hotspot. Start the normal LocSim TestFlight simulation and verify it continues to report the selected simulated location.
5. Check the iPhone's public IP again while LocSim is running.
6. Disconnect the WireGuard tunnel on Windows. The iPhone should lose the VPN exit route or fall back to the hotspot's normal internet route. Reconnect WireGuard and check that the VPN exit returns.

For an incomplete IPv6 route, do not claim a leak-free full tunnel. The exact behavior depends on the imported profile, the Windows adapter and IPv6 support.

## Part E — Undo the experiment

1. Press **Windows + R**, type ncpa.cpl, and press Enter.
2. Open the WireGuard adapter **Properties → Sharing** and uncheck the sharing option.
3. Turn off Windows Mobile Hotspot.
4. Disconnect the WireGuard tunnel.
5. Reconnect the iPhone to your normal Wi-Fi and confirm internet access is back.

## What success proves

If the iPhone public IP goes through WireGuard while LocSim keeps updating the simulated location, you have demonstrated a no-cost way to use both outcomes at once by routing VPN traffic through Windows.

It does **not** prove the custom iOS WireGuard bridge works. WireGuard is running on the PC in this setup. We still need a signed, provisioned iOS build and a direct physical-device test before calling the single-provider LocSim + WireGuard implementation complete.
