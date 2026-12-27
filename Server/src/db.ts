import { existsSync, mkdirSync } from "node:fs";
import { join } from "node:path";
import { DatabaseSync } from "node:sqlite";

/** 结构变化时在末尾追加一条，不改已有的 */
const migrations = [
  `
  CREATE TABLE users (
    id TEXT PRIMARY KEY, created_at INTEGER NOT NULL,
    seq INTEGER NOT NULL DEFAULT 0,          -- 每次写入加一，就是同步游标
    bytes INTEGER NOT NULL DEFAULT 0,        -- 已用空间：记录 + 图片
    optional TEXT NOT NULL DEFAULT '[]'      -- 用户同意上传的敏感分类
  ) STRICT;
  CREATE TABLE identities (
    provider TEXT NOT NULL, subject TEXT NOT NULL,
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    email TEXT, audience TEXT NOT NULL, refresh_token TEXT, created_at INTEGER NOT NULL,
    PRIMARY KEY (provider, subject), UNIQUE (user_id, provider)
  ) STRICT;
  CREATE TABLE sessions (
    token_hash TEXT PRIMARY KEY, user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    device TEXT NOT NULL, created_at INTEGER NOT NULL, used_at INTEGER NOT NULL
  ) STRICT;
  CREATE INDEX sessions_user ON sessions(user_id);
  CREATE TABLE challenges (hash TEXT PRIMARY KEY, expires_at INTEGER NOT NULL) STRICT;
  CREATE TABLE records (
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    kind TEXT NOT NULL, id TEXT NOT NULL, rev INTEGER NOT NULL,
    at INTEGER NOT NULL,                     -- 客户端改动的时间，冲突时比较
    body TEXT,                               -- 为空表示已删除
    PRIMARY KEY (user_id, kind, id)
  ) STRICT;
  CREATE UNIQUE INDEX records_rev ON records(user_id, rev);
  CREATE TABLE blobs (
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    sha TEXT NOT NULL, bytes INTEGER NOT NULL, created_at INTEGER NOT NULL, PRIMARY KEY (user_id, sha)
  ) STRICT;
  CREATE TABLE record_blobs (
    user_id TEXT NOT NULL, kind TEXT NOT NULL, id TEXT NOT NULL, sha TEXT NOT NULL,
    PRIMARY KEY (user_id, kind, id, sha),
    FOREIGN KEY (user_id, kind, id) REFERENCES records(user_id, kind, id) ON DELETE CASCADE
  ) STRICT;
  CREATE INDEX record_blobs_sha ON record_blobs(user_id, sha);
  CREATE TABLE revocations (token TEXT PRIMARY KEY, audience TEXT NOT NULL, created_at INTEGER NOT NULL) STRICT;
  `,
  `
  CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT NOT NULL) STRICT;
  INSERT INTO meta VALUES ('instance', lower(hex(randomblob(8))));   -- 从备份恢复后会变，客户端据此重新核对
  -- 同意上传的敏感分类 → 这次同意的编号。关了再开编号会变，设备据此知道云端是空的
  ALTER TABLE users ADD COLUMN grants TEXT NOT NULL DEFAULT '{}';
  UPDATE users SET grants = (SELECT json_group_object(value, lower(hex(randomblob(8)))) FROM json_each(users.optional));
  ALTER TABLE users DROP COLUMN optional;
  ALTER TABLE blobs ADD COLUMN kind TEXT NOT NULL DEFAULT '';
  UPDATE users SET bytes = (SELECT coalesce(sum(length(CAST(body AS BLOB)) + 200), 0) FROM (SELECT coalesce(body, '') AS body FROM records WHERE user_id = users.id))
    + (SELECT coalesce(sum(bytes), 0) FROM blobs WHERE user_id = users.id);
  `,
];

export type DB = DatabaseSync;

// 旧数据目录原地使用原文件，避免把 SQLite 数据库和它的 WAL 文件拆开。
export function databasePath(dataDir: string): string {
  const current = join(dataDir, "gymgang.db"), legacy = join(dataDir, "liftlog.db");
  return !existsSync(current) && existsSync(legacy) ? legacy : current;
}

export function openDB(dataDir: string): DB {
  mkdirSync(dataDir, { recursive: true, mode: 0o700 });
  const db = new DatabaseSync(databasePath(dataDir));
  db.exec("PRAGMA journal_mode = WAL; PRAGMA synchronous = FULL; PRAGMA foreign_keys = ON; PRAGMA busy_timeout = 5000; PRAGMA secure_delete = ON;");
  const version = (db.prepare("PRAGMA user_version").get() as { user_version: number }).user_version;
  if (version > migrations.length) throw new Error("数据库来自更新版本的服务器，请先更新程序");
  for (let i = version; i < migrations.length; i++) {
    transaction(db, () => { db.exec(migrations[i]!); db.exec(`PRAGMA user_version = ${i + 1}`); });
  }
  return db;
}

/** 每次用备份恢复后都不同 */
export const instanceOf = (db: DB): string => (db.prepare("SELECT value FROM meta WHERE key = 'instance'").get() as { value: string }).value;

/** work 必须是同步的：中途不会插进别的请求 */
export function transaction<T>(db: DB, work: () => T): T {
  db.exec("BEGIN IMMEDIATE");
  try {
    const result = work();
    db.exec("COMMIT");
    return result;
  } catch (error) {
    db.exec("ROLLBACK");
    throw error;
  }
}
