import { createHash, generateKeyPairSync, type KeyObject, sign } from "node:crypto";
import { mkdtempSync, rmSync } from "node:fs";
import { createServer } from "node:http";
import type { AddressInfo } from "node:net";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { createApp } from "../src/app.ts";
import type { Config } from "../src/config.ts";

process.env.NODE_ENV = "test";
export const sha = (data: string | Buffer) => createHash("sha256").update(data).digest("hex");
const b64 = (v: unknown) => Buffer.from(JSON.stringify(v)).toString("base64url");

/** 假的 Apple / Google：自己签发令牌，提供公钥，记录换取和撤销授权的请求 */
export async function startIssuer() {
  const { privateKey, publicKey } = generateKeyPairSync("rsa", { modulusLength: 2048 });
  const other = generateKeyPairSync("rsa", { modulusLength: 2048 }).privateKey;
  const calls: { path: string; fields: Record<string, string> }[] = [];
  const state = { revokeStatus: 200, revokeDelay: 0, codeStatus: 200 };
  const server = createServer(async (req, res) => {
    const chunks: Buffer[] = [];
    for await (const c of req) chunks.push(c as Buffer);
    if (req.url === "/keys") return void res.end(JSON.stringify({ keys: [{ ...publicKey.export({ format: "jwk" }), kid: "k1", alg: "RS256", use: "sig" }] }));
    calls.push({ path: req.url!, fields: Object.fromEntries(new URLSearchParams(Buffer.concat(chunks).toString())) });
    if (req.url === "/revoke") return void setTimeout(() => res.writeHead(state.revokeStatus).end(), state.revokeDelay);
    if (state.codeStatus !== 200) return void res.writeHead(state.codeStatus).end("{}");
    res.end(JSON.stringify({ refresh_token: `refresh-${calls.length}` }));
  });
  await new Promise<void>((done) => server.listen(0, "127.0.0.1", done));
  const url = `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
  function token(claims: Record<string, unknown>, header: Record<string, unknown> = {}, key: KeyObject = privateKey) {
    const now = Math.floor(Date.now() / 1000);
    const data = `${b64({ alg: "RS256", kid: "k1", ...header })}.${b64({ iss: "https://appleid.apple.com", aud: "com.hebiao.gymgang", sub: "apple-1", iat: now, exp: now + 600, email: "a@example.com", email_verified: "true", ...claims })}`;
    return `${data}.${sign("sha256", Buffer.from(data), key).toString("base64url")}`;
  }
  return { url, token, other, calls, state, close: () => server.close() };
}

export type Reply = { status: number; body: any };

export async function startApp(overrides: Partial<Config> = {}, issuer?: { url: string }) {
  const dataDir = mkdtempSync(join(tmpdir(), "liftlog-"));
  const at = issuer?.url ?? "http://127.0.0.1:1";
  const config: Config = {
    host: "127.0.0.1", port: 0, dataDir, appleAudiences: ["com.hebiao.gymgang"], googleAudiences: ["g-client"], devLogin: true, trustProxy: true, contact: "", maxUserBytes: 1_000_000,
    endpoints: { appleKeys: `${at}/keys`, googleKeys: `${at}/keys`, appleToken: `${at}/token`, appleRevoke: `${at}/revoke` }, ...overrides,
  };
  const app = createApp(config);
  await new Promise<void>((done) => app.server.listen(0, "127.0.0.1", done));
  const base = `http://127.0.0.1:${(app.server.address() as AddressInfo).port}`;
  let ip = 0;
  async function call(method: string, path: string, options: { token?: string; body?: unknown; raw?: Buffer<ArrayBuffer>; ip?: string } = {}): Promise<Reply> {
    const headers: Record<string, string> = { "x-forwarded-for": options.ip ?? `10.0.${ip >> 8}.${ip++ & 255}` };
    if (options.token) headers.authorization = `Bearer ${options.token}`;
    const body = options.raw ?? (options.body === undefined ? undefined : JSON.stringify(options.body));
    const res = await fetch(base + path, { method, headers, ...(body === undefined ? {} : { body }) });
    const data = Buffer.from(await res.arrayBuffer());
    return { status: res.status, body: res.headers.get("content-type")?.startsWith("application/json") ? JSON.parse(data.toString()) : data };
  }
  const login = async (name: string) => (await call("POST", "/v1/auth/dev", { body: { name, device: "测试机" } })).body.token as string;
  const push = (token: string, ...changes: Record<string, unknown>[]) => call("POST", "/v1/sync", { token, body: { changes: changes.map((c) => ({ kind: "workout", base: 0, at: 1000, ...c })) } });
  const pull = (token: string, since = 0) => call("GET", `/v1/sync?since=${since}`, { token });
  return { app, config, dataDir, base, call, login, push, pull, close: async () => { await app.close(); rmSync(dataDir, { recursive: true, force: true }); } };
}
