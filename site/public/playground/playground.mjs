const RESERVED_PEER = "10.7.0.1";
const LOCSIM_DEVICE = "10.7.0.0";

function parseIPv4(value) {
  const parts = value.split(".");
  if (parts.length !== 4) return null;
  const bytes = [];
  for (const part of parts) {
    if (!/^(0|[1-9]\d{0,2})$/.test(part)) return null;
    const byte = Number(part);
    if (byte > 255) return null;
    bytes.push(byte);
  }
  return bytes.reduce((total, byte) => (total << 8n) | BigInt(byte), 0n);
}

function parseIPv6(value) {
  let address = value.toLowerCase();
  if (!address || address.includes("%")) return null;

  if (address.includes(".")) {
    const lastColon = address.lastIndexOf(":");
    if (lastColon < 0) return null;
    const ipv4 = parseIPv4(address.slice(lastColon + 1));
    if (ipv4 === null) return null;
    const high = Number((ipv4 >> 16n) & 0xffffn).toString(16);
    const low = Number(ipv4 & 0xffffn).toString(16);
    address = address.slice(0, lastColon + 1) + high + ":" + low;
  }

  const parts = address.split("::");
  if (parts.length > 2) return null;
  const parseGroups = (segment) => {
    if (!segment) return [];
    const groups = segment.split(":");
    if (groups.some(group => !/^[0-9a-f]{1,4}$/.test(group))) return null;
    return groups.map(group => Number.parseInt(group, 16));
  };

  const left = parseGroups(parts[0]);
  if (!left) return null;
  const right = parts.length === 2 ? parseGroups(parts[1]) : [];
  if (!right) return null;

  let groups;
  if (parts.length === 1) {
    if (left.length !== 8) return null;
    groups = left;
  } else {
    const zeroCount = 8 - left.length - right.length;
    if (zeroCount < 1) return null;
    groups = [...left, ...Array(zeroCount).fill(0), ...right];
  }
  if (groups.length !== 8) return null;

  return groups.reduce((total, group) => (total << 16n) | BigInt(group), 0n);
}

export function parseIPAddress(value) {
  if (typeof value !== "string") return null;
  const trimmed = value.trim();
  const ipv4 = parseIPv4(trimmed);
  if (ipv4 !== null) return { family: 4, bits: 32, value: ipv4 };
  const ipv6 = parseIPv6(trimmed);
  if (ipv6 !== null) return { family: 6, bits: 128, value: ipv6 };
  return null;
}

export function parseCIDR(value) {
  if (typeof value !== "string") throw new Error("Each AllowedIPs entry must be a CIDR such as 10.0.0.0/8.");
  const parts = value.trim().split("/");
  if (parts.length !== 2 || !/^\d{1,3}$/.test(parts[1])) {
    throw new Error(`Invalid AllowedIPs entry: ${value}`);
  }
  const address = parseIPAddress(parts[0]);
  const prefix = Number(parts[1]);
  if (!address || prefix < 0 || prefix > address.bits) {
    throw new Error(`Invalid IP address or prefix length: ${value}`);
  }
  const mask = prefix === 0 ? 0n : ((1n << BigInt(prefix)) - 1n) << BigInt(address.bits - prefix);
  return { family: address.family, bits: address.bits, mask, network: address.value & mask, source: value.trim() };
}

export function addressMatchesCIDR(addressText, cidrText) {
  const address = parseIPAddress(addressText);
  const cidr = parseCIDR(cidrText);
  return !!address && address.family === cidr.family && (address.value & cidr.mask) === cidr.network;
}

export function evaluatePacket({ source, destination, protocol = "tcp", allowedIPs = [] }) {
  const destinationAddress = parseIPAddress(destination);
  if (!destinationAddress) {
    return { decision: "drop", title: "Invalid destination address", reason: "The destination is not a valid IPv4 or IPv6 address." };
  }
  const sourceAddress = parseIPAddress(source);
  if (!sourceAddress) {
    return { decision: "drop", title: "Invalid source address", reason: "The source is not a valid IPv4 or IPv6 address." };
  }

  const routes = allowedIPs.map(parseCIDR);

  // Reserve the LocSim peer before checking any WireGuard route, including default routes.
  if (destination === RESERVED_PEER) {
    if (source === LOCSIM_DEVICE && protocol.toLowerCase() === "tcp") {
      return {
        decision: "local",
        title: "Handled locally by LocSim",
        reason: "This is the expected LocSim device-to-peer IPv4 TCP flow. It is reflected locally before WireGuard route selection."
      };
    }
    return {
      decision: "drop",
      title: "Blocked reserved-peer traffic",
      reason: "Traffic to 10.7.0.1 that does not match LocSim's expected TCP source and destination is dropped, even with a WireGuard default route."
    };
  }

  const match = routes.find(route =>
    route.family === destinationAddress.family &&
    (destinationAddress.value & route.mask) === route.network
  );
  if (match) {
    return {
      decision: "wireguard",
      title: "Forwarded to WireGuard",
      reason: `The destination matches ${match.source}. The packet is selected for the WireGuard engine.`
    };
  }

  return {
    decision: "drop",
    title: "Not selected for WireGuard",
    reason: "The destination does not match any AllowedIPs route. If this packet reaches the provider boundary, it is dropped rather than forwarded to WireGuard."
  };
}

const presets = {
  local: { source: "10.7.0.0", destination: "10.7.0.1", protocol: "tcp", allowedIPs: ["0.0.0.0/0", "::/0"] },
  full4: { source: "192.0.2.10", destination: "8.8.8.8", protocol: "tcp", allowedIPs: ["0.0.0.0/0"] },
  "split-in": { source: "192.0.2.10", destination: "10.42.5.6", protocol: "tcp", allowedIPs: ["10.0.0.0/8"] },
  "split-out": { source: "192.0.2.10", destination: "8.8.8.8", protocol: "tcp", allowedIPs: ["10.0.0.0/8"] },
  full6: { source: "2001:db8::2", destination: "2606:4700:4700::1111", protocol: "udp", allowedIPs: ["::/0"] },
  "bad-local": { source: "10.7.0.0", destination: "10.7.0.1", protocol: "udp", allowedIPs: ["0.0.0.0/0", "::/0"] }
};

function renderResult(result, destination) {
  const resultBox = document.getElementById("routing-result");
  const outcomeNode = document.getElementById("flow-outcome");
  const outcome = result.decision;
  resultBox.dataset.outcome = outcome;
  outcomeNode.dataset.outcome = outcome;
  document.getElementById("outcome-mark").textContent = outcome === "local" ? "L" : outcome === "wireguard" ? "W" : "×";
  document.getElementById("flow-icon").textContent = outcome === "local" ? "L" : outcome === "wireguard" ? "WG" : "×";
  document.getElementById("outcome-label").textContent = result.title;
  document.getElementById("outcome-description").textContent = result.reason;
  document.getElementById("decision-reason").textContent = result.reason;
  document.getElementById("flow-destination").textContent = destination;
  document.getElementById("flow-label").textContent = outcome === "local" ? "LocSim local" : outcome === "wireguard" ? "WireGuard" : "Dropped";
  document.getElementById("flow-subtitle").textContent = outcome === "local" ? "Loopback reflection" : outcome === "wireguard" ? "AllowedIPs match" : "No forwarding";
}

function readForm() {
  const form = document.getElementById("packet-form");
  const data = new FormData(form);
  const allowedText = String(data.get("allowedIPs") || "");
  return {
    source: String(data.get("source") || "").trim(),
    destination: String(data.get("destination") || "").trim(),
    protocol: String(data.get("protocol") || "tcp"),
    allowedIPs: allowedText.split(/\r?\n/).map(line => line.trim()).filter(Boolean)
  };
}

function runForm() {
  const packet = readForm();
  try {
    const result = evaluatePacket(packet);
    renderResult(result, packet.destination);
    const routeCount = document.getElementById("route-count");
    routeCount.textContent = `${packet.allowedIPs.length} route${packet.allowedIPs.length === 1 ? "" : "s"}`;
    return true;
  } catch (error) {
    renderResult({ decision: "drop", title: "Invalid route configuration", reason: error instanceof Error ? error.message : "Check your AllowedIPs entries." }, packet.destination);
    document.getElementById("route-count").textContent = "Invalid routes";
    return false;
  }
}

function applyPreset(name) {
  const preset = presets[name];
  if (!preset) return;
  document.getElementById("source-address").value = preset.source;
  document.getElementById("destination-address").value = preset.destination;
  document.getElementById("protocol").value = preset.protocol;
  document.getElementById("allowed-ips").value = preset.allowedIPs.join("\n");
  document.querySelectorAll("[data-preset]").forEach(button => {
    button.setAttribute("aria-pressed", String(button.dataset.preset === name));
  });
  runForm();
}

function startPlayground() {
  const form = document.getElementById("packet-form");
  if (form) {
    form.addEventListener("submit", event => {
      event.preventDefault();
      document.querySelectorAll("[data-preset]").forEach(button => button.setAttribute("aria-pressed", "false"));
      runForm();
    });
    document.querySelectorAll("[data-preset]").forEach(button => {
      button.addEventListener("click", () => applyPreset(button.dataset.preset));
    });
    document.getElementById("reset-simulator").addEventListener("click", () => applyPreset("local"));
    applyPreset("local");
  }

  let installPrompt = null;
  const installButton = document.getElementById("install-app");
  window.addEventListener("beforeinstallprompt", event => {
    event.preventDefault();
    installPrompt = event;
    installButton.hidden = false;
  });
  if (installButton) {
    installButton.addEventListener("click", async () => {
      if (!installPrompt) return;
      installPrompt.prompt();
      await installPrompt.userChoice;
      installPrompt = null;
      installButton.hidden = true;
    });
  }
  window.addEventListener("appinstalled", () => {
    if (installButton) installButton.hidden = true;
  });

  if ("serviceWorker" in navigator) {
    navigator.serviceWorker.register("./sw.js", { scope: "./" }).catch(() => {
      // The interactive simulator still works online when offline caching is unavailable.
    });
  }
}

if (typeof document !== "undefined") {
  if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", startPlayground, { once: true });
  else startPlayground();
}
