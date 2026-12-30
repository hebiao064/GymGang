import { createServer, type IncomingMessage, type Server, type ServerResponse } from "node:http";
import { Accounts, type AnyIdentity, type Session } from "./accounts.ts";
import type { Config } from "./config.ts";
import { openDB } from "./db.ts";
import { WordFilter } from "./filter.ts";
import { HttpError, optionalString, RateLimiter, readJSON, sendJSON, Slots, string } from "./http.ts";
import { type Provider, Verifier } from "./identity.ts";
import { Moments, parseDraft, parsePage, parseReport, parseText, parseTime, UUID } from "./moments.ts";
import { type Language, languageOf, renderIntro, renderInvite, renderPage, renderSupport, renderPost, renderReview } from "./pages.ts";
import { reviewed, sweepReviews } from "./review.ts";
import { parseRoutine, parseSharing, Routines } from "./routines.ts";
import { MAX_BLOB, parseChanges, parseOptional, parseShas, Sync } from "./sync.ts";

type Context = { req: IncomingMessage; res: ServerResponse; url: URL; params: string[] };
/** 返回值作为 JSON 发出；返回 undefined 表示自己已经写好了回应 */
type Handler = (c: Context) => Promise<unknown> | unknown;
type UserHandler = (c: Context, session: Session) => Promise<unknown> | unknown;

export function createApp(config: Config): { server: Server; accounts: Accounts; sync: Sync; close: () => Promise<void>; maintain: () => Promise<void> } {
  const db = openDB(config.dataDir);
  const accounts = new Accounts(db, config), sync = new Sync(db, config.dataDir, config.maxUserBytes), verifier = new Verifier(config);
  const filter = new WordFilter(config.dataDir), moments = new Moments(db, filter), routines = new Routines(db, filter, moments);
  const signInLimit = new RateLimiter(30), userLimit = new RateLimiter(1200), pageLimit = new RateLimiter(120);
  const postLimit = new RateLimiter(10), commentLimit = new RateLimiter(20), friendLimit = new RateLimiter(20), reportLimit = new RateLimiter(10), routineLimit = new RateLimiter(120);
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
  const moment = (method: string, path: string, handler: UserHandler, limit?: RateLimiter) => user(method, new RegExp(`^/v1/moments/${path}$`), (c, s) => {
    limit?.take(s.userID);
    moments.ensure(s.userID);
    return handler(c, s);
  });
  /** 内容随时可能被删掉或改成不公开，不让浏览器和中间的缓存留着 */
  const page = (path: RegExp, render: (c: Context, language: Language) => string, images = "") => open("GET", path, (c) => {
    const html = render(c, languageOf(c.req, c.url));
    c.res.writeHead(200, { "content-type": "text/html; charset=utf-8", "content-security-policy": `default-src 'none'; ${images}style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'`, "x-content-type-options": "nosniff", "referrer-policy": "no-referrer", "cache-control": "no-store", vary: "accept-language" }).end(html);
    return undefined;
  });
  const providers = config.devLogin ? "(apple|google|dev)" : "(apple|google)";

  open("GET", /^\/healthz$/, () => { db.prepare("SELECT 1").get(); return { ok: true }; });
  page(/^\/(privacy|terms)$/, (c, language) => renderPage(c.params[0]!, language, config.contact));
  page(/^\/support$/, (_, language) => renderSupport(language, config.contact));
  page(/^\/$/, (_, language) => renderIntro(language));
  // 不公开的、还没到时间的、删掉的都显示同一页，看不出区别
  page(new RegExp(`^/w/(${UUID})$`), (c, language) => {
    pageLimit.take(address(c.req));
    const post = moments.publicPost(c.params[0]!);
    return post ? renderPost(language, c.params[0]!, post) : renderIntro(language);
  });
  page(/^\/u\/([a-z0-9]{10})$/, (c, language) => {
    pageLimit.take(address(c.req));
    const name = moments.inviter(c.params[0]!);
    return name === undefined ? renderIntro(language) : renderInvite(language, c.params[0]!, name);
  });
  // 处理举报时看照片，网址由 moderate.ts 生成
  page(/^\/review\/([\w-]{32})$/, (c, language) => {
    pageLimit.take(address(c.req));
    const pictures = reviewed(db, c.params[0]!);
    return pictures ? renderReview(c.params[0]!, pictures.length) : renderIntro(language);
  }, "img-src 'self'; ");
  open("GET", /^\/review\/([\w-]{32})\/(\d)$/, async (c) => {
    const picture = reviewed(db, c.params[0]!)?.[Number(c.params[1])];
    if (!picture) throw new HttpError(404, "not_found");
    await sync.sendBlob(picture.user, picture.sha, c.res, "image/jpeg");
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

  // 朋友圈，规则见 moments.ts
  const sha = "([0-9a-f]{64})", id = `(${UUID})`;
  moment("GET", "me", (_, s) => moments.me(s.userID));
  moment("PUT", "me", async (c, s) => moments.update(s.userID, await readJSON(c.req)));
  moment("GET", "feed", (c, s) => {
    const tab = c.url.searchParams.get("tab") ?? "plaza";
    if (tab !== "plaza" && tab !== "friends") throw new HttpError(400, "bad_request", "tab 不对");
    return moments.feed(s.userID, tab, parsePage(c.url.searchParams, 20));
  });
  moment("GET", `people/${id}`, (c, s) => moments.person(s.userID, c.params[0]!));
  moment("GET", `people/${id}/posts`, (c, s) => moments.personPosts(s.userID, c.params[0]!, parsePage(c.url.searchParams, 20)));
  moment("PUT", `people/${id}/settings`, async (c, s) => moments.setSettings(s.userID, c.params[0]!, await readJSON(c.req)));
  moment("GET", `posts/${id}`, (c, s) => moments.post(s.userID, c.params[0]!));
  moment("PUT", `posts/${id}`, async (c, s) => moments.save(s.userID, c.params[0]!, parseDraft(await readJSON(c.req, 256 * 1024))), postLimit);
  moment("DELETE", `posts/${id}`, (c, s) => { moments.remove(s.userID, c.params[0]!); return {}; });
  moment("PUT", `posts/${id}/like`, (c, s) => moments.like(s.userID, c.params[0]!, true));
  moment("DELETE", `posts/${id}/like`, (c, s) => moments.like(s.userID, c.params[0]!, false));
  moment("PUT", `posts/${id}/comments/${id}`, async (c, s) => {
    const body = await readJSON(c.req), text = parseText(body.text, 300);
    if (!text) throw new HttpError(400, "bad_request", "评论是空的");
    return moments.comment(s.userID, c.params[0]!, c.params[1]!, text, optionalString(body, "replyTo", 36));
  }, commentLimit);
  moment("DELETE", `posts/${id}/comments/${id}`, (c, s) => { moments.removeComment(s.userID, c.params[0]!, c.params[1]!); return {}; });
  moment("GET", `photos/${id}/${sha}`, async (c, s) => { await sync.sendBlob(moments.photoOwner(s.userID, c.params[0]!, c.params[1]!), c.params[1]!, c.res, "image/jpeg"); return undefined; });
  moment("GET", `avatars/${id}/${sha}`, async (c, s) => { await sync.sendBlob(moments.avatarOwner(s.userID, c.params[0]!, c.params[1]!), c.params[1]!, c.res, "image/jpeg"); return undefined; });
  moment("GET", "notices", (c, s) => moments.notices(s.userID, parsePage(c.url.searchParams, 30)));
  moment("POST", "notices/read", async (c, s) => moments.markRead(s.userID, parseTime((await readJSON(c.req)).upTo)));
  moment("GET", "friends", (_, s) => moments.friends(s.userID));
  moment("GET", "codes/([a-z0-9]{1,20})", (c, s) => moments.byCode(s.userID, c.params[0]!), friendLimit);
  moment("PUT", `friends/${id}`, (c, s) => moments.request(s.userID, c.params[0]!), friendLimit);
  moment("POST", `friends/${id}/accept`, (c, s) => moments.accept(s.userID, c.params[0]!));
  moment("DELETE", `friends/${id}`, (c, s) => moments.leave(s.userID, c.params[0]!));
  moment("POST", "reports", async (c, s) => { moments.report(s.userID, parseReport(await readJSON(c.req))); return {}; }, reportLimit);

  // 给朋友看的训练模板，规则见 routines.ts。写的接口只认登录的人，没有写别人的
  moment("GET", "routines", (c, s) => routines.friends(s.userID, parsePage(c.url.searchParams, 50)));
  moment("GET", "routines/mine", (_, s) => routines.mine(s.userID));
  moment("PUT", "routines/mine", async (c, s) => routines.setAll(s.userID, parseSharing(await readJSON(c.req))), routineLimit);
  moment("GET", "routines/favorites", (_, s) => routines.favorites(s.userID));
  moment("PUT", `routines/${id}`, async (c, s) => {
    const body = await readJSON(c.req, 256 * 1024);
    if (!("on" in body)) return routines.save(s.userID, c.params[0]!, parseRoutine(body));
    routines.setOne(s.userID, c.params[0]!, parseSharing(body));
    return {};
  }, routineLimit);
  moment("DELETE", `routines/${id}`, (c, s) => { routines.remove(s.userID, c.params[0]!); return {}; });
  moment("GET", `people/${id}/routines`, (c, s) => routines.of(s.userID, c.params[0]!));
  moment("GET", `people/${id}/routines/${id}`, (c, s) => routines.one(s.userID, c.params[0]!, c.params[1]!));
  moment("PUT", `people/${id}/routines/${id}/favorite`, (c, s) => routines.favorite(s.userID, c.params[0]!, c.params[1]!), routineLimit);
  moment("DELETE", `people/${id}/routines/${id}/favorite`, (c, s) => { routines.unfavorite(s.userID, c.params[0]!, c.params[1]!); return {}; });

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
    // 不记录 IP、令牌和内容，看举报照片的临时网址也不记
    res.on("finish", () => { if (process.env.NODE_ENV !== "test") console.log(`${req.method} ${req.url?.split("?")[0]?.replace(/^\/review\/[^/]*/, "/review/…")} ${res.statusCode} ${Date.now() - started}ms`); });
    handle(req, res).catch(async (error: unknown) => {
      if (res.headersSent) { res.destroy(); return; }
      const known = error instanceof HttpError;
      if (!known && !req.destroyed) console.error(error);
      // 请求体不大就先收完再回应，直接断开的话对方看不到错误原因；太大的不再接收
      if (!req.complete) {
        if (Number(req.headers["content-length"] ?? Infinity) <= MAX_BLOB) for await (const _ of req) { /* 丢掉 */ }
        else res.setHeader("connection", "close");
      }
      await sendJSON(req, res, known ? error.status : 500, { error: known ? { code: error.code, message: error.message, ...(error.kind ? { kind: error.kind } : {}) } : { code: "internal", message: "" } });
    }).catch(() => res.destroy());
  });
  server.requestTimeout = 120_000;

  const maintain = async () => { for (const limit of [signInLimit, userLimit, pageLimit, postLimit, commentLimit, friendLimit, reportLimit, routineLimit]) limit.sweep(); accounts.sweep(); sweepReviews(db); await sync.sweep(); await accounts.revokePending(); };
  const close = async () => { await new Promise<void>((done) => { server.close(() => done()); server.closeIdleConnections(); }); db.close(); };
  return { server, accounts, sync, close, maintain };
}
