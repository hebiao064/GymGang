import assert from "node:assert/strict";
import { createPublicKey, generateKeyPairSync, verify } from "node:crypto";
import { after, before, test } from "node:test";
import { loadConfig } from "../src/config.ts";
import { startApp, startIssuer } from "./helpers.ts";

const ec = generateKeyPairSync("ec", { namedCurve: "P-256" });
let issuer: Awaited<ReturnType<typeof startIssuer>>, s: Awaited<ReturnType<typeof startApp>>;
before(async () => {
  issuer = await startIssuer();
  s = await startApp({ apple: { teamID: "TEAM", keyID: "KEY", privateKey: ec.privateKey.export({ type: "pkcs8", format: "pem" }) as string } }, issuer);
});
after(async () => { await s.close(); issuer.close(); });

const nonce = async () => (await s.call("POST", "/v1/auth/challenge", { body: {} })).body.nonce as string;
async function appleBody(claims: Record<string, unknown> = {}, extra: Record<string, unknown> = {}) {
  const n = await nonce();
  return { token: issuer.token({ nonce: n, ...claims }), nonce: n, device: "iPhone", ...extra };
}
const apple = async (claims: Record<string, unknown> = {}, extra: Record<string, unknown> = {}) => s.call("POST", "/v1/auth/apple", { body: await appleBody(claims, extra) });
const revoked = () => issuer.calls.filter((c) => c.path === "/revoke");
const google = async (claims: Record<string, unknown> = {}) => {
  const n = await nonce();
  return { nonce: n, token: issuer.token({ iss: "https://accounts.google.com", aud: "g-client", sub: "google-1", email: "g@example.com", email_verified: true, nonce: n, ...claims }) };
};

test("Apple 登录：第一次建账号，再次登录回到同一个账号", async () => {
  const first = await apple(), second = await apple({ email: undefined });
  assert.equal(first.status, 200);
  assert.equal(first.body.isNew, true);
  assert.equal(second.body.isNew, false);
  assert.equal(second.body.user.id, first.body.user.id);
  assert.equal(second.body.user.identities[0].email, "a@example.com", "之后的登录不带邮箱时保留原来的");
  assert.equal((await s.call("GET", "/v1/me", { token: first.body.token })).status, 200);
});

test("伪造或不属于这个 App 的令牌一律拒绝", async () => {
  const now = Math.floor(Date.now() / 1000);
  const bad: [string, Record<string, unknown>][] = [
    ["别的 App", { aud: "com.other.app" }], ["多个 aud", { aud: ["com.hebiao.gymgang"] }], ["别的签发方", { iss: "https://evil.example" }], ["Google 的签发方", { iss: "https://accounts.google.com" }],
    ["过期", { exp: now - 120 }], ["没有过期时间", { exp: undefined }], ["未来签发", { iat: now + 3600 }], ["nonce 不同", { nonce: "x" }], ["没有 nonce", { nonce: undefined }], ["没有用户", { sub: "" }],
  ];
  for (const [name, claims] of bad) assert.equal((await apple(claims)).status, 401, name);
  const forged = async (header: Record<string, unknown>, tamper = (t: string) => t, key = undefined as typeof issuer.other | undefined) => {
    const n = await nonce();
    return (await s.call("POST", "/v1/auth/apple", { body: { token: tamper(issuer.token({ nonce: n }, header, key)), nonce: n } })).status;
  };
  assert.equal(await forged({}, (t) => t, issuer.other), 401, "别人的私钥");
  assert.equal(await forged({ alg: "none" }, (t) => t.split(".").slice(0, 2).join(".") + "."), 401, "alg none");
  assert.equal(await forged({ alg: "HS256" }), 401, "换算法");
  assert.equal(await forged({ kid: "nope" }), 401, "没见过的公钥");
  assert.equal(await forged({}, (t) => { const [h, , sig] = t.split("."); return `${h}.${Buffer.from('{"sub":"admin"}').toString("base64url")}.${sig}`; }), 401, "改过内容");
  assert.equal(await forged({}, () => "abc"), 401, "不是令牌");
});

test("随机数只能用一次，也不能自己编", async () => {
  const n = await nonce(), token = issuer.token({ nonce: n }), body = { token, nonce: n };
  assert.equal((await s.call("POST", "/v1/auth/apple", { body })).status, 200);
  const replay = await s.call("POST", "/v1/auth/apple", { body });
  assert.deepEqual([replay.status, replay.body.error.code], [401, "challenge_expired"]);
  assert.equal((await s.call("POST", "/v1/auth/apple", { body: { token: issuer.token({ nonce: "mine" }), nonce: "mine" } })).status, 401);
});

test("Google 登录是另一个账号；绑定后两种方式进同一个账号", async () => {
  const mine = (await apple({ sub: "link-a" })).body, g = await s.call("POST", "/v1/auth/google", { body: await google({ sub: "link-g" }) });
  assert.equal(g.status, 200);
  assert.notEqual(g.body.user.id, mine.user.id, "不按邮箱自动合并");
  const taken = await s.call("POST", "/v1/me/identities/google", { token: mine.token, body: await google({ sub: "link-g" }) });
  assert.deepEqual([taken.status, taken.body.error.code], [409, "identity_in_use"]);
  const linked = await s.call("POST", "/v1/me/identities/google", { token: mine.token, body: await google({ sub: "link-g2" }) });
  assert.deepEqual(linked.body.identities.map((i: { provider: string }) => i.provider), ["apple", "google"]);
  assert.equal((await s.call("POST", "/v1/auth/google", { body: await google({ sub: "link-g2" }) })).body.user.id, mine.user.id);
  assert.equal((await s.call("DELETE", "/v1/me/identities/apple", { token: mine.token })).status, 200);
  const last = await s.call("DELETE", "/v1/me/identities/google", { token: mine.token });
  assert.deepEqual([last.status, last.body.error.code], [409, "last_identity"]);
});

test("没有令牌、乱写的令牌、退出后的令牌都不能用", async () => {
  for (const token of [undefined, "", "abc"]) assert.equal((await s.call("GET", "/v1/me", token === undefined ? {} : { token })).status, 401);
  const a = await s.login("logout"), b = await s.login("logout"), c = await s.login("logout");
  await s.call("POST", "/v1/signout", { token: a, body: {} });
  assert.deepEqual([(await s.pull(a)).status, (await s.pull(b)).status], [401, 200]);
  await s.call("POST", "/v1/signout", { token: b, body: { everywhere: true } });
  assert.deepEqual([(await s.pull(b)).status, (await s.pull(c)).status], [401, 401]);
});

test("注销：撤销 Apple 授权并删光数据；撤销失败会留着重试", async () => {
  issuer.calls.length = 0;
  issuer.state.revokeStatus = 500;
  const me = (await apple({ sub: "gone" }, { code: "auth-code" })).body;
  const exchange = issuer.calls[0]!;
  assert.deepEqual([exchange.path, exchange.fields.code, exchange.fields.client_id], ["/token", "auth-code", "com.hebiao.gymgang"]);
  const [h, p, sig] = exchange.fields.client_secret!.split(".") as [string, string, string];
  assert.ok(verify("sha256", Buffer.from(`${h}.${p}`), { key: createPublicKey(ec.publicKey.export({ type: "spki", format: "pem" })), dsaEncoding: "ieee-p1363" }, Buffer.from(sig, "base64url")), "client_secret 签名要对");
  assert.deepEqual(JSON.parse(Buffer.from(h, "base64url").toString()), { alg: "ES256", kid: "KEY" });
  await s.push(me.token, { id: "w1", body: "{}" });
  assert.equal((await s.call("DELETE", "/v1/me", { token: me.token })).status, 200);
  assert.equal((await s.call("GET", "/v1/me", { token: me.token })).status, 401);
  while (!revoked().length) await new Promise((done) => setTimeout(done, 5));
  await new Promise((done) => setTimeout(done, 50));
  issuer.state.revokeStatus = 200;
  await s.app.maintain();
  assert.deepEqual(issuer.calls.filter((c) => c.path === "/revoke").map((c) => c.fields.token), ["refresh-1", "refresh-1"]);
  await s.app.maintain();
  assert.equal(issuer.calls.filter((c) => c.path === "/revoke").length, 2, "成功后不再重试");
  const again = (await apple({ sub: "gone" })).body;
  assert.equal(again.isNew, true);
  assert.deepEqual((await s.pull(again.token)).body.records, []);
});

test("注销不等 Apple 的回应；没换到长期授权时能补一次", async () => {
  issuer.state.codeStatus = 500;
  const claims = { sub: "slow" }, me = (await apple(claims, { code: "bad" })).body;
  assert.equal(me.user.needsApple, true, "换授权失败，注销前要补");
  issuer.state.codeStatus = 200;
  const linked = await s.call("POST", "/v1/me/identities/apple", { token: me.token, body: await appleBody(claims, { code: "good" }) });
  assert.deepEqual([linked.status, linked.body.needsApple], [200, false]);
  issuer.calls.length = 0;
  issuer.state.revokeDelay = 1000;
  const started = Date.now();
  assert.equal((await s.call("DELETE", "/v1/me", { token: me.token })).status, 200);
  assert.ok(Date.now() - started < 500);
  await s.app.maintain();
  issuer.state.revokeDelay = 0;
  assert.equal(issuer.calls.filter((c) => c.path === "/revoke").length, 1);
});

test("登录接口按 IP 限流", async () => {
  const statuses = [];
  for (let i = 0; i < 32; i++) statuses.push((await s.call("POST", "/v1/auth/challenge", { body: {}, ip: "9.9.9.9" })).status);
  assert.equal(statuses.filter((x) => x === 429).length >= 1, true);
  assert.equal((await s.call("POST", "/v1/auth/challenge", { body: {}, ip: "9.9.9.8" })).status, 200);
});

test("开发登录关掉就不存在，也不能在正式环境打开", async () => {
  const closed = await startApp({ devLogin: false });
  assert.equal((await closed.call("POST", "/v1/auth/dev", { body: { name: "x" } })).status, 404);
  await closed.close();
  assert.throws(() => loadConfig({ DEV_LOGIN: "1", NODE_ENV: "production" }));
  assert.throws(() => loadConfig({ DEV_LOGIN: "1", HOST: "0.0.0.0" }));
  assert.throws(() => loadConfig({ DEV_LOGIN: "1", TRUST_PROXY: "1" }));
  assert.throws(() => loadConfig({ APPLE_TEAM_ID: "T" }), /都填/);
});

test("隐私政策和用户协议：两种语言、联系方式会转义", async () => {
  const p = await startApp({ contact: "a\"<b>@example.com" });
  const text = async (path: string) => { const r = await p.call("GET", path); assert.equal(r.status, 200); return r.body.toString() as string; };
  for (const name of ["privacy", "terms"]) {
    const en = await text(`/${name}?lang=en`), zh = await text(`/${name}?lang=zh`);
    assert.match(en, /<html lang="en">/); assert.doesNotMatch(en.replace("简体中文", ""), /[一-龥]/);
    assert.match(zh, /<html lang="zh-Hans">/);
    assert.equal(en.split("<h2>").length, zh.split("<h2>").length, "两种语言的条目要一样多");
    assert.doesNotMatch(en, /<b>/);
  }
  assert.match(await text("/privacy"), /<html lang="en">/, "默认英文");
  assert.equal((await p.call("POST", "/privacy")).status, 405);
  await p.close();
});

test("技术支持页：打开就看得到邮箱、怎么注销和两份说明，不收集东西；没填联系方式也能打开", async () => {
  const p = await startApp({ contact: "help@example.com" }), none = await startApp();
  const text = async (app: typeof p, path: string) => { const r = await app.call("GET", path); assert.equal(r.status, 200); return r.body.toString() as string; };
  const mail = '<a href="mailto:help@example.com">help@example.com</a>';
  for (const [lang, remove, us] of [["en", "Delete account", "contact us"], ["zh", "注销账号", "联系我们"]]) {
    const page = await text(p, `/support?lang=${lang}`);
    for (const part of ["GymGang", mail, remove!, `/privacy?lang=${lang}`, `/terms?lang=${lang}`]) assert.ok(page.includes(part), `${lang} ${part}`);
    assert.doesNotMatch(page, /<(form|input|script|img)/);
    for (const name of ["privacy", "terms"]) assert.ok((await text(p, `/${name}?lang=${lang}`)).includes(mail), `${lang} ${name}`);
    assert.ok((await text(p, `/terms?lang=${lang}`)).includes(`<a href="mailto:help@example.com">${us}</a>`), "正文里也能点开写信");
    assert.doesNotMatch(await text(none, `/support?lang=${lang}`), /mailto|id="contact"/);
  }
  const en = await text(p, "/support?lang=en");
  assert.doesNotMatch(en.replace("简体中文", ""), /[一-龥]/);
  assert.ok((await text(p, "/?lang=en")).includes("/support?lang=en"));
  await p.close();
  await none.close();
});
