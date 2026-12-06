import test from "node:test";
import assert from "node:assert/strict";
import { addressMatchesCIDR, evaluatePacket, parseCIDR, parseIPAddress } from "../public/playground/playground.mjs";

test("parses IPv4 and rejects malformed addresses", () => {
  assert.equal(parseIPAddress("8.8.8.8")?.family, 4);
  assert.equal(parseIPAddress("256.8.8.8"), null);
  assert.equal(parseIPAddress("8.8.8"), null);
});

test("parses compressed and expanded IPv6", () => {
  assert.equal(parseIPAddress("2606:4700:4700::1111")?.family, 6);
  assert.equal(parseIPAddress("2001:0db8:0000:0000:0000:0000:0000:0002")?.family, 6);
  assert.equal(parseIPAddress("2001:db8:::1"), null);
});

test("matches IPv4 and IPv6 CIDR prefixes", () => {
  assert.equal(addressMatchesCIDR("10.42.5.6", "10.0.0.0/8"), true);
  assert.equal(addressMatchesCIDR("11.42.5.6", "10.0.0.0/8"), false);
  assert.equal(addressMatchesCIDR("2606:4700:4700::1111", "::/0"), true);
  assert.equal(addressMatchesCIDR("2001:db8::2", "2001:db8::/32"), true);
});

test("rejects invalid CIDR prefix lengths", () => {
  assert.throws(() => parseCIDR("10.0.0.0/33"));
  assert.throws(() => parseCIDR("2001:db8::/129"));
  assert.throws(() => parseCIDR("not-an-ip/24"));
});

test("LocSim expected TCP packet wins over WireGuard defaults", () => {
  const result = evaluatePacket({
    source: "10.7.0.0",
    destination: "10.7.0.1",
    protocol: "tcp",
    allowedIPs: ["0.0.0.0/0", "::/0"]
  });
  assert.equal(result.decision, "local");
});

test("unexpected traffic to the reserved LocSim peer is dropped", () => {
  const result = evaluatePacket({
    source: "10.7.0.0",
    destination: "10.7.0.1",
    protocol: "udp",
    allowedIPs: ["0.0.0.0/0", "::/0"]
  });
  assert.equal(result.decision, "drop");
});

test("full-tunnel IPv4 and IPv6 destinations are selected", () => {
  assert.equal(evaluatePacket({ source: "192.0.2.10", destination: "8.8.8.8", allowedIPs: ["0.0.0.0/0"] }).decision, "wireguard");
  assert.equal(evaluatePacket({ source: "2001:db8::2", destination: "2606:4700:4700::1111", allowedIPs: ["::/0"] }).decision, "wireguard");
});

test("split-tunnel destinations outside AllowedIPs are not forwarded", () => {
  assert.equal(evaluatePacket({ source: "192.0.2.10", destination: "10.42.5.6", allowedIPs: ["10.0.0.0/8"] }).decision, "wireguard");
  assert.equal(evaluatePacket({ source: "192.0.2.10", destination: "8.8.8.8", allowedIPs: ["10.0.0.0/8"] }).decision, "drop");
});
