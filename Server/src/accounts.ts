import { createHash, randomBytes, randomUUID } from "node:crypto";
import type { Config } from "./config.ts";
import { type DB, transaction } from "./db.ts";
import { HttpError } from "./http.ts";
import { AppleClient, type Identity } from "./identity.ts";

const DAY = 86_400_000;
/** 这么久没用过的登录会失效 */
const SESSION_IDLE = 180 * DAY;
const CHALLENGE_LIFE = 10 * 60_000;
const hash = (value: string) => createHash("sha256").update(value).digest("hex");

/** 用户明确同意才上传的敏感分类 */
export const OPTIONAL_KINDS = ["photo", "cycle", "client"] as const;

export type Session = { userID: string; tokenHash: string };
export type AnyIdentity = Identity & { provider: string; refreshToken?: string | undefined };

export class Accounts {
  private db: DB;
  private apple: AppleClient | undefined;
  constructor(db: DB, config: Config) {
    this.db = db;
    this.apple = config.apple && new AppleClient(config.apple, config.endpoints);
  }

  // MARK: 登录

  /** 一次性随机数，写进身份令牌里，防止截获的令牌被重复使用 */
  challenge(now = Date.now()): string {
    const nonce = randomBytes(32).toString("base64url");
    this.db.prepare("INSERT INTO challenges VALUES (?, ?)").run(hash(nonce), now + CHALLENGE_LIFE);
    return nonce;
  }
  consume(nonce: string, now = Date.now()): void {
    const { changes } = this.db.prepare("DELETE FROM challenges WHERE hash = ? AND expires_at > ?").run(hash(nonce), now);
    if (changes !== 1) throw new HttpError(401, "challenge_expired");
  }

  /** 用授权码换长期授权，只为注销时能撤销。换不到不影响登录 */
  async appleRefreshToken(code: string | undefined, audience: string): Promise<string | undefined> {
    if (!code || !this.apple) return undefined;
    try { return await this.apple.refreshToken(code, audience); } catch (error) { console.error(String(error)); return undefined; }
  }

  signIn(identity: AnyIdentity, device: string, now = Date.now()): { token: string; isNew: boolean } {
    return transaction(this.db, () => {
      let userID = this.owner(identity);
      const isNew = !userID;
      if (!userID) {
        userID = randomUUID();
        this.db.prepare("INSERT INTO users (id, created_at) VALUES (?, ?)").run(userID, now);
      }
      this.saveIdentity(userID, identity, now);
      const token = randomBytes(32).toString("base64url");
      this.db.prepare("INSERT INTO sessions VALUES (?, ?, ?, ?, ?)").run(hash(token), userID, device, now, now);
      return { token, isNew };
    });
  }

  /** 给当前账号再绑定一种登录方式 */
  link(userID: string, identity: AnyIdentity, now = Date.now()): void {
    transaction(this.db, () => {
      const owner = this.owner(identity);
      if (owner && owner !== userID) throw new HttpError(409, "identity_in_use");
      const current = this.db.prepare("SELECT subject FROM identities WHERE user_id = ? AND provider = ?").get(userID, identity.provider) as { subject: string } | undefined;
      if (current && current.subject !== identity.subject) throw new HttpError(409, "provider_already_linked");
      this.saveIdentity(userID, identity, now);
    });
  }

  unlink(userID: string, provider: string): void {
    transaction(this.db, () => {
      const all = this.db.prepare("SELECT provider FROM identities WHERE user_id = ?").all(userID) as { provider: string }[];
      if (!all.some((i) => i.provider === provider)) throw new HttpError(404, "not_linked");
      if (all.length === 1) throw new HttpError(409, "last_identity");
      this.queueRevocations(userID, provider);
      this.db.prepare("DELETE FROM identities WHERE user_id = ? AND provider = ?").run(userID, provider);
    });
    void this.revokePending();
  }

  private owner(identity: AnyIdentity): string | undefined {
    return (this.db.prepare("SELECT user_id FROM identities WHERE provider = ? AND subject = ?").get(identity.provider, identity.subject) as { user_id: string } | undefined)?.user_id;
  }
  private saveIdentity(userID: string, i: AnyIdentity, now: number): void {
    // Apple 以后的登录可能不再带邮箱，保留原来的
    this.db.prepare(`INSERT INTO identities (provider, subject, user_id, email, audience, refresh_token, created_at) VALUES (?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT (provider, subject) DO UPDATE SET email = coalesce(excluded.email, email), audience = excluded.audience, refresh_token = coalesce(excluded.refresh_token, refresh_token)`)
      .run(i.provider, i.subject, userID, i.email ?? null, i.audience, i.refreshToken ?? null, now);
  }

  // MARK: 会话

  authenticate(header: string | undefined, now = Date.now()): Session {
    const token = header?.startsWith("Bearer ") ? header.slice(7) : "";
    const tokenHash = hash(token);
    const row = this.db.prepare("SELECT user_id, used_at FROM sessions WHERE token_hash = ?").get(tokenHash) as { user_id: string; used_at: number } | undefined;
    if (!token || !row || row.used_at < now - SESSION_IDLE) throw new HttpError(401, "signed_out");
    if (now - row.used_at > DAY) this.db.prepare("UPDATE sessions SET used_at = ? WHERE token_hash = ?").run(now, tokenHash);
    return { userID: row.user_id, tokenHash };
  }
  signOut(session: Session, everywhere: boolean): void {
    if (everywhere) this.db.prepare("DELETE FROM sessions WHERE user_id = ?").run(session.userID);
    else this.db.prepare("DELETE FROM sessions WHERE token_hash = ?").run(session.tokenHash);
  }

  profile(userID: string): unknown {
    const user = this.db.prepare("SELECT created_at, bytes, grants FROM users WHERE id = ?").get(userID) as { created_at: number; bytes: number; grants: string };
    const identities = this.db.prepare("SELECT provider, subject, email FROM identities WHERE user_id = ? ORDER BY created_at").all(userID);
    const sessions = (this.db.prepare("SELECT count(*) AS n FROM sessions WHERE user_id = ?").get(userID) as { n: number }).n;
    // 登录时没换到 Apple 的长期授权，注销前要用户再确认一次，否则没法撤销
    const needsApple = Boolean(this.apple && this.db.prepare("SELECT 1 FROM identities WHERE user_id = ? AND provider = 'apple' AND refresh_token IS NULL").get(userID));
    return { id: userID, createdAt: user.created_at, bytes: user.bytes, optional: Object.keys(JSON.parse(user.grants)).sort(), identities, sessions, needsApple };
  }

  // MARK: 注销

  /** 删除数据库里的一切；图片文件由调用方接着删。Apple 的授权在后台撤销，不让用户等 */
  deleteAccount(userID: string): void {
    transaction(this.db, () => {
      this.queueRevocations(userID);
      this.db.prepare("DELETE FROM users WHERE id = ?").run(userID);
    });
    void this.revokePending();
  }

  private queueRevocations(userID: string, provider = "apple"): void {
    if (provider !== "apple") return;
    this.db.prepare(`INSERT OR IGNORE INTO revocations SELECT refresh_token, audience, ? FROM identities WHERE user_id = ? AND provider = 'apple' AND refresh_token IS NOT NULL`).run(Date.now(), userID);
  }
  /** 撤销失败的留着，定时重试；30 天还不行就放弃。同一时间只跑一轮，中途又有新的就接着再跑 */
  revokePending(): Promise<void> {
    this.again = true;
    return this.revoking ??= (async () => {
      try { while (this.again) { this.again = false; await this.revokeAll(); } } catch (error) { console.error(error); } finally { this.revoking = undefined; }
    })();
  }
  private again = false;
  private revoking: Promise<void> | undefined;
  private async revokeAll(): Promise<void> {
    if (!this.apple) return;
    for (const { token, audience, created_at } of this.db.prepare("SELECT * FROM revocations").all() as { token: string; audience: string; created_at: number }[]) {
      try { await this.apple.revoke(token, audience); } catch (error) {
        console.error(String(error));
        if (created_at > Date.now() - 30 * DAY) continue;
      }
      this.db.prepare("DELETE FROM revocations WHERE token = ?").run(token);
    }
  }

  sweep(now = Date.now()): void {
    this.db.prepare("DELETE FROM challenges WHERE expires_at < ?").run(now);
    this.db.prepare("DELETE FROM sessions WHERE used_at < ?").run(now - SESSION_IDLE);
  }
}
