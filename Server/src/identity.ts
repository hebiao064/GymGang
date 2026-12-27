import { createPublicKey, sign, verify, type JsonWebKey } from "node:crypto";
import type { Apple, Config } from "./config.ts";
import { HttpError } from "./http.ts";

export type Provider = "apple" | "google";
export type Identity = { subject: string; email?: string; audience: string };
type Claims = { iss?: string; aud?: string; sub?: string; exp?: number; iat?: number; nonce?: string; email?: string; email_verified?: boolean | string };

const invalid = (why: string) => new HttpError(401, "invalid_identity", why);
const timeout = () => AbortSignal.timeout(8000);

/** 登录方的公钥，缓存一小时；遇到没见过的 kid 时提前刷新，但一分钟最多一次 */
class KeySet {
  private keys = new Map<string, JsonWebKey>();
  private fetchedAt = 0;
  private loading: Promise<void> | undefined;
  private url: string;
  constructor(url: string) { this.url = url; }

  async get(kid: string): Promise<JsonWebKey> {
    const age = Date.now() - this.fetchedAt;
    if (age > 3_600_000 || (!this.keys.has(kid) && age > 60_000)) await (this.loading ??= this.load().finally(() => { this.loading = undefined; }));
    const key = this.keys.get(kid);
    if (!key) throw invalid("找不到签名公钥");
    return key;
  }
  private async load(): Promise<void> {
    try {
      const res = await fetch(this.url, { signal: timeout() });
      if (!res.ok) throw new Error(String(res.status));
      const { keys } = (await res.json()) as { keys: (JsonWebKey & { kid: string })[] };
      this.keys = new Map(keys.map((k) => [k.kid, k]));
      this.fetchedAt = Date.now();
    } catch (error) {
      // 已有的公钥还能继续用
      if (this.keys.size === 0) throw new HttpError(503, "provider_unavailable", `取不到公钥：${error}`);
    }
  }
}

/** 验证 Apple / Google 签发的身份令牌 */
export class Verifier {
  private config: Config;
  private keys: Record<Provider, KeySet>;
  constructor(config: Config) {
    this.config = config;
    this.keys = { apple: new KeySet(config.endpoints.appleKeys), google: new KeySet(config.endpoints.googleKeys) };
  }

  async verify(provider: Provider, token: string, nonce: string): Promise<Identity> {
    const parts = token.split(".");
    if (parts.length !== 3) throw invalid("令牌格式不对");
    const [head, payload, signature] = parts as [string, string, string];
    const header = decode<{ alg?: string; kid?: string }>(head);
    // 算法写死，不听令牌自己说的
    if (header.alg !== "RS256" || !header.kid) throw invalid("签名算法不对");
    const key = createPublicKey({ key: await this.keys[provider].get(header.kid), format: "jwk" });
    if (key.asymmetricKeyType !== "rsa" || !verify("sha256", Buffer.from(`${head}.${payload}`), key, Buffer.from(signature, "base64url"))) throw invalid("签名不对");

    const claims = decode<Claims>(payload), now = Date.now() / 1000;
    const issuers = provider === "apple" ? ["https://appleid.apple.com"] : ["https://accounts.google.com", "accounts.google.com"];
    const audiences = provider === "apple" ? this.config.appleAudiences : this.config.googleAudiences;
    if (!claims.iss || !issuers.includes(claims.iss)) throw invalid("签发方不对");
    if (typeof claims.aud !== "string" || !audiences.includes(claims.aud)) throw invalid("不是签给这个 App 的");
    if (typeof claims.exp !== "number" || claims.exp < now - 60) throw invalid("令牌已过期");
    if (typeof claims.iat !== "number" || claims.iat > now + 300) throw invalid("签发时间不对");
    if (claims.nonce !== nonce) throw invalid("nonce 不匹配");
    if (typeof claims.sub !== "string" || !claims.sub) throw invalid("缺少用户标识");
    const identity: Identity = { subject: claims.sub, audience: claims.aud };
    if (typeof claims.email === "string" && String(claims.email_verified) === "true") identity.email = claims.email;
    return identity;
  }
}

function decode<T>(part: string): T {
  try {
    const value = JSON.parse(Buffer.from(part, "base64url").toString("utf8"));
    if (typeof value !== "object" || value === null) throw new Error();
    return value as T;
  } catch { throw invalid("令牌格式不对"); }
}

/** 换取和撤销 Apple 授权。苹果要求注销账号时撤销 */
export class AppleClient {
  private apple: Apple;
  private endpoints: Config["endpoints"];
  constructor(apple: Apple, endpoints: Config["endpoints"]) { this.apple = apple; this.endpoints = endpoints; }

  private secret(audience: string): string {
    const now = Math.floor(Date.now() / 1000), json = (v: unknown) => Buffer.from(JSON.stringify(v)).toString("base64url");
    const data = `${json({ alg: "ES256", kid: this.apple.keyID })}.${json({ iss: this.apple.teamID, iat: now, exp: now + 300, aud: "https://appleid.apple.com", sub: audience })}`;
    return `${data}.${sign("sha256", Buffer.from(data), { key: this.apple.privateKey, dsaEncoding: "ieee-p1363" }).toString("base64url")}`;
  }
  private post(url: string, audience: string, fields: Record<string, string>): Promise<Response> {
    return fetch(url, { method: "POST", signal: timeout(), body: new URLSearchParams({ client_id: audience, client_secret: this.secret(audience), ...fields }) });
  }

  async refreshToken(code: string, audience: string): Promise<string | undefined> {
    const res = await this.post(this.endpoints.appleToken, audience, { code, grant_type: "authorization_code" });
    if (!res.ok) throw new Error(`Apple 换取授权失败 ${res.status}`);
    return ((await res.json()) as { refresh_token?: string }).refresh_token;
  }
  async revoke(token: string, audience: string): Promise<void> {
    const res = await this.post(this.endpoints.appleRevoke, audience, { token, token_type_hint: "refresh_token" });
    if (!res.ok) throw new Error(`Apple 撤销授权失败 ${res.status}`);
  }
}
