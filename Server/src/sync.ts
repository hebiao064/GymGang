import { createHash, randomBytes, randomUUID } from "node:crypto";
import { createWriteStream, existsSync } from "node:fs";
import { mkdir, open, readdir, rename, rm } from "node:fs/promises";
import type { IncomingMessage, ServerResponse } from "node:http";
import { join } from "node:path";
import { pipeline } from "node:stream/promises";
import { OPTIONAL_KINDS } from "./accounts.ts";
import { type DB, instanceOf, transaction } from "./db.ts";
import { HttpError, Lock } from "./http.ts";

/** 服务器不关心内容，只认得分类名。App 新增分类时要在这里加上 */
const KINDS = new Set<string>(["exercise", "routine", "program", "workout", "food", "foodLog", "water", "fasting", "metric", "draft", "prefs", ...OPTIONAL_KINDS]);
const SHA = /^[0-9a-f]{64}$/;
const IMAGE_KINDS = ["exercise", "food", "photo", "moment"];
/** 记录、动态或头像还在用这张图（blobs b） */
const IN_USE = `(EXISTS (SELECT 1 FROM record_blobs r WHERE r.user_id = b.user_id AND r.sha = b.sha)
  OR EXISTS (SELECT 1 FROM post_photos WHERE user_id = b.user_id AND sha = b.sha) OR EXISTS (SELECT 1 FROM post_photos WHERE user_id = b.user_id AND thumb = b.sha)
  OR EXISTS (SELECT 1 FROM profiles WHERE user_id = b.user_id AND avatar = b.sha))`;
const MAX_BODY = 2 * 1024 * 1024;
export const MAX_BLOB = 12 * 1024 * 1024;
/** 每条记录除内容外大约占用的空间，删除标记也算 */
const OVERHEAD = 200;
const PAGE = 500, PAGE_BYTES = 4 * 1024 * 1024;

export type Change = { kind: string; id: string; base: number; at: number; body: string | null; blobs: string[] };
/** 除 ok 外都没有写入 */
export type Outcome = { kind: string; id: string } & ({ status: "ok"; rev: number } | { status: "conflict"; record: Row } | { status: "missing_blobs"; blobs: string[] } | { status: "kind_disabled" | "quota_exceeded" });
type Row = { rev: number; at: number; body: string | null };
type User = { seq: number; bytes: number; grants: Record<string, string> };

const allows = (user: User, kind: string) => !(OPTIONAL_KINDS as readonly string[]).includes(kind) || kind in user.grants;

export class Sync {
  private db: DB;
  private blobDir: string;
  private maxUserBytes: number;
  private instance: string;
  /** 同一个用户的图片文件，增和删不能交错 */
  private files = new Lock();
  constructor(db: DB, dataDir: string, maxUserBytes: number) {
    this.db = db;
    this.blobDir = join(dataDir, "blobs");
    this.maxUserBytes = maxUserBytes;
    this.instance = instanceOf(db);
  }

  // MARK: 记录

  pull(userID: string, since: number): unknown {
    const user = this.user(userID), records: unknown[] = [];
    let next = since, size = 0, more = false;
    const rows = this.db.prepare("SELECT kind, id, rev, at, body FROM records WHERE user_id = ? AND rev > ? ORDER BY rev").iterate(userID, since) as Iterable<{ kind: string; id: string; rev: number; at: number; body: string | null }>;
    for (const row of rows) {
      if (records.length >= PAGE || (size > 0 && size + (row.body?.length ?? 0) > PAGE_BYTES)) { more = true; break; }
      next = row.rev;
      size += row.body?.length ?? 0;
      records.push(row);
    }
    // instance 变了，或 seq 比客户端见过的还小，都说明服务器恢复过旧备份，客户端要重新核对
    return { records, next, more, grants: user.grants, instance: this.instance, seq: user.seq };
  }

  /**
   * base 是客户端改动前看到的版本。云端已经有更新的版本时不写入，连同云端内容返回 conflict，由客户端决定留哪一个。
   * 整批在一个事务里，每条各有结果。
   */
  async push(userID: string, changes: Change[]): Promise<{ results: Outcome[] }> {
    const dropped = new Set<string>();
    const results = transaction(this.db, () => {
      const user = this.user(userID);
      let { seq, bytes } = user;
      const find = this.db.prepare("SELECT rev, at, body FROM records WHERE user_id = ? AND kind = ? AND id = ?");
      const upsert = this.db.prepare(`INSERT INTO records (user_id, kind, id, rev, at, body) VALUES (?, ?, ?, ?, ?, ?)
        ON CONFLICT (user_id, kind, id) DO UPDATE SET rev = excluded.rev, at = excluded.at, body = excluded.body`);
      const hasBlob = this.db.prepare("SELECT 1 FROM blobs WHERE user_id = ? AND sha = ?");
      const oldBlobs = this.db.prepare("SELECT sha FROM record_blobs WHERE user_id = ? AND kind = ? AND id = ?");
      const unlinkBlobs = this.db.prepare("DELETE FROM record_blobs WHERE user_id = ? AND kind = ? AND id = ?");
      const linkBlob = this.db.prepare("INSERT OR IGNORE INTO record_blobs VALUES (?, ?, ?, ?)");

      const outcomes = changes.map((c): Outcome => {
        const { kind, id } = c;
        if (!allows(user, kind)) return { kind, id, status: "kind_disabled" };
        const current = find.get(userID, kind, id) as Row | undefined;
        // 上次写成功了但回应丢了，客户端又发一遍
        if (current && current.rev > c.base && current.body === c.body) return { kind, id, status: "ok", rev: current.rev };
        if (current && current.rev > c.base) return { kind, id, status: "conflict", record: current };
        // 云端本来就没有，不必留删除标记
        if (!current && c.body === null) return { kind, id, status: "ok", rev: seq };
        const missing = c.blobs.filter((sha) => !hasBlob.get(userID, sha));
        if (missing.length) return { kind, id, status: "missing_blobs", blobs: missing };
        const size = bytes + Buffer.byteLength(c.body ?? "") - Buffer.byteLength(current?.body ?? "") + (current ? 0 : OVERHEAD);
        if (size > bytes && size > this.maxUserBytes) return { kind, id, status: "quota_exceeded" };
        bytes = size;
        for (const { sha } of oldBlobs.all(userID, kind, id) as { sha: string }[]) if (!c.blobs.includes(sha)) dropped.add(sha);
        seq += 1;
        upsert.run(userID, kind, id, seq, Math.min(c.at, Date.now()), c.body);
        unlinkBlobs.run(userID, kind, id);
        for (const sha of c.blobs) linkBlob.run(userID, kind, id, sha);
        return { kind, id, status: "ok", rev: seq };
      });
      this.db.prepare("UPDATE users SET seq = ?, bytes = ? WHERE id = ?").run(seq, bytes, userID);
      return outcomes;
    });
    await this.removeUnused(userID, dropped);
    return { results };
  }

  /** 改变允许上传的敏感分类。关掉的分类从云端直接抹掉，不留删除标记，否则别的设备会跟着删本机数据 */
  async setOptional(userID: string, kinds: string[]): Promise<void> {
    const dropped = new Set<string>();
    transaction(this.db, () => {
      const user = this.user(userID);
      for (const kind of Object.keys(user.grants).filter((k) => !kinds.includes(k))) {
        // 包括传上来还没被记录引用的
        for (const { sha } of this.db.prepare("SELECT sha FROM record_blobs WHERE user_id = ?1 AND kind = ?2 UNION SELECT sha FROM blobs WHERE user_id = ?1 AND kind = ?2").all(userID, kind) as { sha: string }[]) dropped.add(sha);
        const { n } = this.db.prepare(`SELECT coalesce(sum(length(CAST(coalesce(body, '') AS BLOB)) + ${OVERHEAD}), 0) AS n FROM records WHERE user_id = ? AND kind = ?`).get(userID, kind) as { n: number };
        this.db.prepare("DELETE FROM records WHERE user_id = ? AND kind = ?").run(userID, kind);
        this.db.prepare("UPDATE users SET bytes = bytes - ? WHERE id = ?").run(n, userID);
      }
      const grants = Object.fromEntries(kinds.map((k) => [k, user.grants[k] ?? randomBytes(8).toString("hex")]));
      this.db.prepare("UPDATE users SET grants = ? WHERE id = ?").run(JSON.stringify(grants), userID);
    });
    await this.removeUnused(userID, dropped);
  }

  private user(userID: string): User {
    const row = this.db.prepare("SELECT seq, bytes, grants FROM users WHERE id = ?").get(userID) as { seq: number; bytes: number; grants: string } | undefined;
    // 请求处理到一半时账号注销了
    if (!row) throw new HttpError(401, "signed_out");
    return { ...row, grants: JSON.parse(row.grants) as Record<string, string> };
  }

  // MARK: 图片

  missingBlobs(userID: string, shas: string[]): { missing: string[] } {
    const has = this.db.prepare("SELECT 1 FROM blobs WHERE user_id = ? AND sha = ?");
    // 文件意外丢失时也要设备补传
    return { missing: shas.filter((sha) => !has.get(userID, sha) || !existsSync(join(this.blobDir, userID, sha))) };
  }

  async putBlob(userID: string, sha: string, kind: string, req: IncomingMessage): Promise<void> {
    const declared = Number(req.headers["content-length"] ?? NaN);
    if (!(declared > 0)) throw new HttpError(411, "length_required");
    if (declared > MAX_BLOB) throw new HttpError(413, "too_large");
    if (!IMAGE_KINDS.includes(kind)) throw new HttpError(400, "bad_request", "kind 不对");
    const check = (size: number) => {
      const user = this.user(userID);
      if (!allows(user, kind)) throw new HttpError(409, "kind_disabled");
      if (user.bytes + size > this.maxUserBytes) throw new HttpError(413, "quota_exceeded");
    };
    check(declared);
    const folder = join(this.blobDir, userID), temp = join(folder, `.${randomUUID()}`);
    await mkdir(folder, { recursive: true, mode: 0o700 });
    try {
      const digest = createHash("sha256");
      let size = 0;
      await pipeline(req, async function* (source) {
        for await (const chunk of source as AsyncIterable<Buffer>) {
          size += chunk.length;
          if (size > MAX_BLOB) throw new HttpError(413, "too_large");
          digest.update(chunk);
          yield chunk;
        }
      }, createWriteStream(temp, { mode: 0o600, flush: true }));
      if (digest.digest("hex") !== sha) throw new HttpError(400, "hash_mismatch");
      await this.files.run(userID, async () => {
        const known = Boolean(this.db.prepare("SELECT 1 FROM blobs WHERE user_id = ? AND sha = ?").get(userID, sha));
        // 上传期间账号可能注销了、同意可能撤回了，空间也可能被别的上传用掉了
        check(known ? 0 : size);
        await rename(temp, join(folder, sha));
        transaction(this.db, () => {
          // 又传了一次说明马上要用，从现在起再留一天；敏感分类关掉时要能找到它
          if (known) return void this.db.prepare("UPDATE blobs SET created_at = ?1, kind = iif(?2, ?3, kind) WHERE user_id = ?4 AND sha = ?5").run(Date.now(), Number((OPTIONAL_KINDS as readonly string[]).includes(kind)), kind, userID, sha);
          if (!this.db.prepare("SELECT 1 FROM users WHERE id = ?").get(userID)) return;
          this.db.prepare("INSERT INTO blobs (user_id, sha, bytes, created_at, kind) VALUES (?, ?, ?, ?, ?)").run(userID, sha, size, Date.now(), kind);
          this.db.prepare("UPDATE users SET bytes = bytes + ? WHERE id = ?").run(size, userID);
        });
      });
    } finally { await rm(temp, { force: true }); }
  }

  async sendBlob(userID: string, sha: string, res: ServerResponse, type = "application/octet-stream"): Promise<void> {
    if (!this.db.prepare("SELECT 1 FROM blobs WHERE user_id = ? AND sha = ?").get(userID, sha)) throw new HttpError(404, "not_found");
    const file = await open(join(this.blobDir, userID, sha)).catch(() => { throw new HttpError(404, "not_found"); });
    // 对方可能随时断开，文件一定要关上
    try {
      res.writeHead(200, { "content-type": type, "content-length": (await file.stat()).size, "cache-control": "private, no-store", "x-content-type-options": "nosniff" });
      await pipeline(file.createReadStream({ autoClose: false }), res);
    } finally { await file.close(); }
  }

  private async removeUnused(userID: string, shas: Set<string>): Promise<void> {
    if (shas.size) await this.files.run(userID, () => this.removeUnusedNow(userID, shas));
  }
  private async removeUnusedNow(userID: string, shas: Set<string>): Promise<void> {
    const gone = transaction(this.db, () => [...shas].filter((sha) => {
      const row = this.db.prepare(`DELETE FROM blobs AS b WHERE b.user_id = ? AND b.sha = ? AND NOT ${IN_USE} RETURNING bytes`).get(userID, sha) as { bytes: number } | undefined;
      if (row) this.db.prepare("UPDATE users SET bytes = bytes - ? WHERE id = ?").run(row.bytes, userID);
      return Boolean(row);
    }));
    for (const sha of gone) await rm(join(this.blobDir, userID, sha), { force: true });
  }

  async removeFiles(userID: string): Promise<void> { await this.files.run(userID, () => rm(join(this.blobDir, userID), { recursive: true, force: true })); }

  /** 启动时调用：上次被中断时留下的文件，数据库里没有的都删掉 */
  async cleanFiles(): Promise<void> {
    const folders = existsSync(this.blobDir) ? await readdir(this.blobDir) : [];
    for (const userID of folders) {
      if (!this.db.prepare("SELECT 1 FROM users WHERE id = ?").get(userID)) { await this.removeFiles(userID); continue; }
      const known = new Set((this.db.prepare("SELECT sha FROM blobs WHERE user_id = ?").all(userID) as { sha: string }[]).map((b) => b.sha));
      for (const name of await readdir(join(this.blobDir, userID))) if (!known.has(name)) await rm(join(this.blobDir, userID, name), { force: true });
    }
  }

  /** 传上来却一直没用上的，或者动态删掉后没人用的图片，一天后清掉 */
  async sweep(now = Date.now()): Promise<void> {
    const rows = this.db.prepare(`SELECT user_id, sha FROM blobs b WHERE created_at < ? AND NOT ${IN_USE}`).all(now - 86_400_000) as { user_id: string; sha: string }[];
    for (const { user_id, sha } of rows) await this.removeUnused(user_id, new Set([sha]));
  }
}

// MARK: 校验请求

export function parseChanges(value: unknown): Change[] {
  const bad = (why: string) => new HttpError(400, "bad_request", why);
  if (!Array.isArray(value) || value.length > PAGE) throw bad("changes 不对");
  const seen = new Set<string>();
  return value.map((raw): Change => {
    const c = (raw ?? {}) as Record<string, unknown>;
    if (typeof c.kind !== "string" || !KINDS.has(c.kind)) throw bad("kind 不对");
    if (typeof c.id !== "string" || !/^[A-Za-z0-9_.-]{1,80}$/.test(c.id)) throw bad("id 不对");
    if (!Number.isSafeInteger(c.base) || (c.base as number) < 0) throw bad("base 不对");
    if (!Number.isSafeInteger(c.at) || (c.at as number) < 0) throw bad("at 不对");
    const body = c.body ?? null;
    if (body !== null && (typeof body !== "string" || Buffer.byteLength(body) > MAX_BODY)) throw bad("body 不对");
    const key = `${c.kind}/${c.id}`;
    if (seen.has(key)) throw bad("同一条记录出现了两次");
    seen.add(key);
    return { kind: c.kind, id: c.id, base: c.base as number, at: c.at as number, body, blobs: body === null ? [] : parseShas(c.blobs ?? [], 20) };
  });
}

export function parseShas(value: unknown, max = PAGE): string[] {
  if (!Array.isArray(value) || value.length > max || !value.every((s) => typeof s === "string" && SHA.test(s))) throw new HttpError(400, "bad_request", "sha 不对");
  return [...new Set(value as string[])];
}

export function parseOptional(value: unknown): string[] {
  if (!Array.isArray(value) || !value.every((k) => (OPTIONAL_KINDS as readonly unknown[]).includes(k))) throw new HttpError(400, "bad_request", "optional 不对");
  return [...new Set(value as string[])].sort();
}
