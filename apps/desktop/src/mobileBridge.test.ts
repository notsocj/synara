import { describe, expect, it } from "vitest";

import {
  backendHeaderLines,
  backendPath,
  bearerTokenMatches,
  isBridgedPath,
  tailscaleIPv4,
} from "./mobileBridge";

const iface = (address: string, internal = false) => ({
  address,
  family: "IPv4" as const,
  internal,
  netmask: "255.255.255.255",
  mac: "00:00:00:00:00:00",
  cidr: null,
});

describe("mobileBridge", () => {
  it("binds only to a Tailscale CGNAT address", () => {
    expect(tailscaleIPv4({ en0: [iface("192.168.1.20")], utun4: [iface("100.101.102.103")] })).toBe(
      "100.101.102.103",
    );
    expect(tailscaleIPv4({ en0: [iface("192.168.1.20")], x: [iface("100.128.0.1")] })).toBeNull();
    expect(tailscaleIPv4({ lo0: [iface("100.64.0.1", true)] })).toBeNull();
  });

  it("admits only the exact pairing token", () => {
    expect(bearerTokenMatches("Bearer secret-token", "secret-token")).toBe(true);
    expect(bearerTokenMatches("bearer secret-token", "secret-token")).toBe(true);
    expect(bearerTokenMatches("Bearer secret-tokem", "secret-token")).toBe(false);
    expect(bearerTokenMatches("secret-token", "secret-token")).toBe(false);
    expect(bearerTokenMatches(undefined, "secret-token")).toBe(false);
    expect(bearerTokenMatches("Bearer ", "")).toBe(false);
  });

  it("exposes only the RPC socket routes", () => {
    expect(isBridgedPath("/ws?x-synara-protocol-epoch=1")).toBe(true);
    expect(isBridgedPath("/ws/negotiate")).toBe(true);
    expect(isBridgedPath("/api/auth/pairing-token")).toBe(false);
    expect(isBridgedPath("/ws/../api/auth/session")).toBe(false);
    expect(isBridgedPath("/")).toBe(false);
  });

  it("serves chat images to GET only", () => {
    expect(isBridgedPath("/attachments/att_v2_abc-1")).toBe(true);
    expect(isBridgedPath("/api/local-image?path=/x.png&grant=g")).toBe(true);
    expect(isBridgedPath("/attachments/att_1", "POST")).toBe(false);
    expect(isBridgedPath("/attachments/objects/a.png")).toBe(false);
    expect(isBridgedPath("/api/attachments/upload")).toBe(false);
  });

  it("accepts photo uploads and cancellations as POST only", () => {
    expect(isBridgedPath("/api/attachments/upload?threadId=t&type=image", "POST")).toBe(true);
    expect(isBridgedPath("/api/attachments/cancel", "POST")).toBe(true);
    expect(isBridgedPath("/api/attachments/upload", "PUT")).toBe(false);
    expect(isBridgedPath("/api/attachments/../auth/session", "POST")).toBe(false);
    expect(isBridgedPath("/api/auth/pairing-token", "POST")).toBe(false);
  });

  it("replaces any phone-supplied token with the desktop token", () => {
    expect(backendPath("/ws?token=evil&wsToken=x&x-synara-protocol-epoch=1", "desk")).toBe(
      "/ws?x-synara-protocol-epoch=1&token=desk",
    );
  });

  it("strips phone credentials, origin and cookies before forwarding", () => {
    const lines = backendHeaderLines(
      [
        "Host",
        "100.101.102.103:3774",
        "Authorization",
        "Bearer secret",
        "Origin",
        "http://evil.example",
        "Cookie",
        "synara_session=abc",
        "X-Forwarded-For",
        "1.2.3.4",
        "Upgrade",
        "websocket",
        "Sec-WebSocket-Key",
        "abc==",
      ],
      51234,
    );
    expect(lines).toEqual([
      "Host: 127.0.0.1:51234",
      "Upgrade: websocket",
      "Sec-WebSocket-Key: abc==",
    ]);
  });
});
