import { createServer, type IncomingMessage, type Server, type ServerResponse } from "node:http";
import { Accounts, type AnyIdentity, type Session } from "./accounts.ts";
import type { Config } from "./config.ts";
import { openDB } from "./db.ts";
import { HttpError, optionalString, RateLimiter, readJSON, sendJSON, Slots, string } from "./http.ts";
import { type Provider, Verifier } from "./identity.ts";
import { renderPage } from "./pages.ts";
import { MAX_BLOB, parseChanges, parseOptional, parseShas, Sync } from "./sync.ts";

type Context = { req: IncomingMessage; res: ServerResponse; url: URL; params: string[] };
/** 返回值作为 JSON 发出；返回 undefined 表示自己已经写好了回应 */
type Handler = (c: Context) => Promise<unknown> | unknown;
type UserHandler = (c: Context, session: Session) => Promise<unknown> | unknown;

export function createApp(config: Config): { server: Server; accounts: Accounts; sync: Sync; close: () => Promise<void>; maintain: () => Promise<void> } {
  const db = openDB(config.dataDir);
  const accounts = new Accounts(db, config), sync = new Sync(db, config.dataDir, config.maxUserBytes), verifier = new Verifier(config);
  const signInLimit = new RateLimiter(30), userLimit = new RateLimiter(1200);
  // App 自己最多同时 4 个请求，几台设备一起用也够；写入要把整批读进内存，单独限制
  const slots = new Slots(16), writing = new Slots(2);

  const address = (req: IncomingMessage) => (config.trustProxy ? String(req.headers["x-forwarded-for"] ?? "").split(",").at(-1)?.trim() : "") || req.socket.remoteAddress || "?";

  async function identity(c: Context): Promise<AnyIdentity & { device: string }> {
    const provider = c.params[0] as Provider | "dev", body = await readJSON(c.req);
    const device = optionalString(body, "device", 100) ?? "";
    if (provider === "dev") return { provider, subject: string(body, "name", 40), audience: "dev", device };
    const nonce = string(body, "nonce", 100), token = string(body, "token");
    accounts.consume(nonce);
    const verified = await verifier.verify(provider, token, nonce);
    const refreshToken = provider === "apple" ? await accounts.appleRefreshToken(optionalString(body, "code", 2048), verified.audience) : undefined;
    return { ...verified, provider, refreshToken, device };
  }

  const routes: [method: string, path: RegExp, handler: Handler][] = [];
  const open = (method: string, path: RegExp, handler: Handler) => routes.push([method, path, handler]);
  const user = (method: string, path: RegExp, handler: UserHandler) => routes.push([method, path, (c) => {
    const session = accounts.authenticate(c.req.headers.authorization);
    userLimit.take(session.userID);
    return slots.run(session.userID, () => handler(c, session));
  }]);
  const providers = config.devLogin ? "(apple|google|dev)" : "(apple|google)";

  open("GET", /^\/healthz$/, () => { db.prepare("SELECT 1").get(); return { ok: true }; });
  open("GET", /^\/(privacy|terms)$/, (c) => {
    c.res.writeHead(200, { "content-type": "text/html; charset=utf-8", "content-security-policy": "default-src 'none'; style-src 'unsafe-inline'", "x-content-type-options": "nosniff", vary: "accept-language" })
      .end(renderPage(c.params[0]!, c.req, c.url, config.contact));
    return undefined;
  });
  open("POST", /^\/v1\/auth\/challenge$/, (c) => { signInLimit.take(address(c.req)); return { nonce: accounts.challenge() }; });
  open("POST", new RegExp(`^/v1/auth/${providers}$`), async (c) => {
    signInLimit.take(address(c.req));
    const who = await identity(c), { token, isNew } = accounts.signIn(who, who.device);
    return { token, isNew, user: accounts.profile(accounts.authenticate(`Bearer ${token}`).userID) };
  });

  user("GET", /^\/v1\/me$/, (_, s) => accounts.profile(s.userID));
  user("POST", /^\/v1\/signout$/, async (c, s) => { accounts.signOut(s, (await readJSON(c.req)).everywhere === true); return {}; });
  user("DELETE", /^\/v1\/me$/, async (_, s) => { accounts.deleteAccount(s.userID); await sync.removeFiles(s.userID); return {}; });
  user("PUT", /^\/v1\/me\/optional$/, async (c, s) => { await sync.setOptional(s.userID, parseOptional((await readJSON(c.req)).kinds)); return accounts.profile(s.userID); });
  user("POST", new RegExp(`^/v1/me/identities/${providers}$`), async (c, s) => { accounts.link(s.userID, await identity(c)); return accounts.profile(s.userID); });
  user("DELETE", new RegExp(`^/v1/me/identities/${providers}$`), async (c, s) => { accounts.unlink(s.userID, c.params[0]!); return accounts.profile(s.userID); });

  user("GET", /^\/v1\/sync$/, (c, s) => {
    const since = Number(c.url.searchParams.get("since") ?? 0);
    if (!Number.isSafeInteger(since) || since < 0) throw new HttpError(400, "bad_request");
    return sync.pull(s.userID, since);
  });
  user("POST", /^\/v1\/sync$/, (c, s) => writing.run(s.userID, async () => sync.push(s.userID, parseChanges((await readJSON(c.req, 12 * 1024 * 1024)).changes))));
  user("POST", /^\/v1\/blobs\/missing$/, async (c, s) => sync.missingBlobs(s.userID, parseShas((await readJSON(c.req)).shas)));
  user("PUT", /^\/v1\/blobs\/([0-9a-f]{64})$/, async (c, s) => { await sync.putBlob(s.userID, c.params[0]!, c.url.searchParams.get("kind") ?? "", c.req); return {}; });
  user("GET", /^\/v1\/blobs\/([0-9a-f]{64})$/, async (c, s) => { await sync.sendBlob(s.userID, c.params[0]!, c.res); return undefined; });

  async function handle(req: IncomingMessage, res: ServerResponse): Promise<void> {
    const url = new URL(req.url ?? "/", "http://localhost");
    const matches = routes.flatMap(([method, path, handler]) => { const m = path.exec(url.pathname); return m ? [{ method, handler, params: m.slice(1) }] : []; });
    const match = matches.find((m) => m.method === req.method);
    if (!match) throw new HttpError(matches.length ? 405 : 404, "not_found");
    const result = await match.handler({ req, res, url, params: match.params });
    if (result !== undefined) await sendJSON(req, res, 200, result);
  }

  const server = createServer((req, res) => {
    const started = Date.now();
    // 不记录 IP、令牌和内容
    res.on("finish", () => { if (process.env.NODE_ENV !== "test") console.log(`${req.method} ${req.url?.split("?")[0]} ${res.statusCode} ${Date.now() - started}ms`); });
    handle(req, res).catch(async (error: unknown) => {
      if (res.headersSent) { res.destroy(); return; }
      const known = error instanceof HttpError;
      if (!known && !req.destroyed) console.error(error);
      // 请求体不大就先收完再回应，直接断开的话对方看不到错误原因；太大的不再接收
      if (!req.complete) {
        if (Number(req.headers["content-length"] ?? Infinity) <= MAX_BLOB) for await (const _ of req) { /* 丢掉 */ }
        else res.setHeader("connection", "close");
      }
      await sendJSON(req, res, known ? error.status : 500, { error: { code: known ? error.code : "internal", message: known ? error.message : "" } });
    }).catch(() => res.destroy());
  });
  server.requestTimeout = 120_000;

  const maintain = async () => { signInLimit.sweep(); userLimit.sweep(); accounts.sweep(); await sync.sweep(); await accounts.revokePending(); };
  const close = async () => { await new Promise<void>((done) => { server.close(() => done()); server.closeIdleConnections(); }); db.close(); };
  return { server, accounts, sync, close, maintain };
}
