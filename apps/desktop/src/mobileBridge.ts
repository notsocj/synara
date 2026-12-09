// FILE: mobileBridge.ts
// Purpose: Lets a paired phone reach the local backend over Tailscale, and nothing else.
// The bridge listens only on this Mac's Tailscale address, admits only requests that
// carry the pairing token, and forwards just the WebSocket routes to the loopback backend
// with the desktop's own token, so the phone gets the same access as the desktop UI.
// It also forwards the chat timeline's image reads and the phone's photo uploads.

import * as Crypto from "node:crypto";
import * as Fs from "node:fs";
import * as Http from "node:http";
import * as Net from "node:net";
import * as OS from "node:os";
import * as Path from "node:path";
import type { Duplex } from "node:stream";

export const MOBILE_BRIDGE_DEFAULT_PORT = 3774;

export interface MobileBridgeBackend {
  readonly port: number;
  readonly token: string;
}

export interface MobileBridgeHandle {
  close(): void;
}

// Tailscale hands out IPv4 addresses from the CGNAT range 100.64.0.0/10.
export function tailscaleIPv4(
  interfaces: NodeJS.Dict<OS.NetworkInterfaceInfo[]> = OS.networkInterfaces(),
): string | null {
  for (const entries of Object.values(interfaces)) {
    for (const entry of entries ?? []) {
      if (entry.family !== "IPv4" || entry.internal) continue;
      const [first, second] = entry.address.split(".").map(Number);
      if (first === 100 && second !== undefined && second >= 64 && second <= 127) {
        return entry.address;
      }
    }
  }
  return null;
}

function digest(value: string): Buffer {
  return Crypto.createHash("sha256").update(value).digest();
}

/** Constant-time comparison of the presented bearer token with the pairing token. */
export function bearerTokenMatches(authorization: string | undefined, expected: string): boolean {
  const match = /^Bearer\s+(\S+)$/i.exec(authorization ?? "");
  if (!match || expected.length === 0) return false;
  return Crypto.timingSafeEqual(digest(match[1]!), digest(expected));
}

/**
 * The phone reaches the RPC socket and its negotiation route, GETs of chat images (an
 * attachment by id, and a workspace image the socket already granted a preview of), and
 * POSTs that upload a photo for its next message or cancel one it didn't send.
 */
export function isBridgedPath(rawUrl: string | undefined, method = "GET"): boolean {
  const pathname = new URL(rawUrl ?? "/", "http://bridge").pathname;
  if (pathname === "/ws" || pathname === "/ws/negotiate") return true;
  if (method === "POST") {
    return pathname === "/api/attachments/upload" || pathname === "/api/attachments/cancel";
  }
  if (method !== "GET") return false;
  return pathname === "/api/local-image" || /^\/attachments\/[A-Za-z0-9_-]+$/.test(pathname);
}

/** The request path with the phone's own credentials replaced by the desktop's token. */
export function backendPath(rawUrl: string | undefined, backendToken: string): string {
  const url = new URL(rawUrl ?? "/", "http://bridge");
  for (const name of ["token", "wsToken"]) url.searchParams.delete(name);
  url.searchParams.set("token", backendToken);
  return `${url.pathname}${url.search}`;
}

// The backend must see a plain loopback client: no phone credential, origin or cookie.
const DROPPED_HEADERS = new Set(["authorization", "origin", "cookie", "host", "forwarded"]);

export function backendHeaderLines(rawHeaders: readonly string[], backendPort: number): string[] {
  const lines = [`Host: 127.0.0.1:${backendPort}`];
  for (let index = 0; index + 1 < rawHeaders.length; index += 2) {
    const name = rawHeaders[index]!;
    const lower = name.toLowerCase();
    if (DROPPED_HEADERS.has(lower) || lower.startsWith("x-forwarded-")) continue;
    lines.push(`${name}: ${rawHeaders[index + 1]}`);
  }
  return lines;
}

function backendHeaders(
  rawHeaders: readonly string[],
  backendPort: number,
): Http.OutgoingHttpHeaders {
  const headers: Http.OutgoingHttpHeaders = {};
  for (const line of backendHeaderLines(rawHeaders, backendPort)) {
    const separator = line.indexOf(":");
    headers[line.slice(0, separator)] = line.slice(separator + 2);
  }
  return headers;
}

function readOrCreateToken(tokenPath: string): string {
  try {
    const existing = Fs.readFileSync(tokenPath, "utf8").trim();
    if (existing.length >= 32) return existing;
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code !== "ENOENT") throw error;
  }
  const token = Crypto.randomBytes(32).toString("base64url");
  Fs.writeFileSync(tokenPath, `${token}\n`, { mode: 0o600 });
  return token;
}

function readConfig(configPath: string): { enabled: boolean; port: number } {
  try {
    const parsed = JSON.parse(Fs.readFileSync(configPath, "utf8")) as {
      enabled?: unknown;
      port?: unknown;
    };
    const port =
      typeof parsed.port === "number" && Number.isInteger(parsed.port) && parsed.port > 0
        ? parsed.port
        : MOBILE_BRIDGE_DEFAULT_PORT;
    return { enabled: parsed.enabled === true, port };
  } catch {
    return { enabled: false, port: MOBILE_BRIDGE_DEFAULT_PORT };
  }
}

function refuse(socket: Duplex, status: string): void {
  socket.end(`HTTP/1.1 ${status}\r\nConnection: close\r\nContent-Length: 0\r\n\r\n`);
}

const TAILSCALE_RETRY_MS = 30_000;

/**
 * Starts the bridge when `<homeDir>/mobile/bridge.json` says `{"enabled": true}`. It listens
 * once this Mac has a Tailscale address, checking again every 30 seconds until it does. The pairing token lives in `<homeDir>/mobile/token` (mode 0600);
 * delete it and restart to revoke every paired phone.
 */
export function startMobileBridge(input: {
  readonly homeDir: string;
  readonly getBackend: () => MobileBridgeBackend | null;
  readonly log: (message: string) => void;
}): MobileBridgeHandle | null {
  const dir = Path.join(input.homeDir, "mobile");
  const config = readConfig(Path.join(dir, "bridge.json"));
  if (!config.enabled) return null;
  Fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
  const pairingToken = readOrCreateToken(Path.join(dir, "token"));

  const admit = (request: Http.IncomingMessage): MobileBridgeBackend | string => {
    if (!bearerTokenMatches(request.headers.authorization, pairingToken)) {
      return "401 Unauthorized";
    }
    if (!isBridgedPath(request.url, request.method)) return "404 Not Found";
    return input.getBackend() ?? "503 Service Unavailable";
  };

  const server = Http.createServer((request, response) => {
    const backend = admit(request);
    if (typeof backend === "string") {
      response.writeHead(Number.parseInt(backend, 10), { Connection: "close" }).end();
      return;
    }
    const upstream = Http.request(
      {
        host: "127.0.0.1",
        port: backend.port,
        method: request.method,
        path: backendPath(request.url, backend.token),
        headers: backendHeaders(request.rawHeaders, backend.port),
      },
      (upstreamResponse) => {
        response.writeHead(upstreamResponse.statusCode ?? 502, upstreamResponse.headers);
        upstreamResponse.pipe(response);
      },
    );
    upstream.on("error", () => {
      if (!response.headersSent) response.writeHead(502, { Connection: "close" });
      response.end();
    });
    request.pipe(upstream);
  });

  server.on("upgrade", (request: Http.IncomingMessage, socket: Duplex, head: Buffer) => {
    const backend = admit(request);
    if (typeof backend === "string") {
      refuse(socket, backend);
      return;
    }
    const upstream = Net.connect(backend.port, "127.0.0.1", () => {
      const lines = [
        `${request.method} ${backendPath(request.url, backend.token)} HTTP/1.1`,
        ...backendHeaderLines(request.rawHeaders, backend.port),
      ];
      upstream.write(`${lines.join("\r\n")}\r\n\r\n`);
      if (head.length > 0) upstream.write(head);
      upstream.pipe(socket);
      socket.pipe(upstream);
    });
    const closeBoth = () => {
      upstream.destroy();
      socket.destroy();
    };
    upstream.on("error", closeBoth);
    socket.on("error", closeBoth);
    upstream.on("close", () => socket.destroy());
    socket.on("close", () => upstream.destroy());
  });

  let retry: NodeJS.Timeout | undefined;
  let waitingLogged = false;
  const listen = () => {
    retry = undefined;
    const host = tailscaleIPv4();
    if (!host) {
      if (!waitingLogged) input.log("mobile bridge waiting for a Tailscale address");
      waitingLogged = true;
      retry = setTimeout(listen, TAILSCALE_RETRY_MS).unref();
      return;
    }
    server.listen(config.port, host, () => {
      input.log(`mobile bridge listening on ${host}:${config.port}`);
    });
  };
  server.on("error", (error) => {
    input.log(`mobile bridge error: ${error.message}`);
    // A failed bind (address gone, port taken) leaves the server closed; try again later.
    if (!server.listening && retry === undefined) {
      retry = setTimeout(listen, TAILSCALE_RETRY_MS).unref();
    }
  });
  listen();
  return {
    close: () => {
      clearTimeout(retry);
      server.close();
    },
  };
}
