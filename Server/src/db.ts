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
  `
  CREATE TABLE profiles (
    user_id TEXT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
    name TEXT NOT NULL DEFAULT '', avatar TEXT,   -- 图片在自己的 blobs 里
    code TEXT NOT NULL UNIQUE,                    -- 二维码和邀请链接里的号码
    look_back INTEGER NOT NULL DEFAULT 0,         -- 别人能看多少天内的动态，0 是全部
    banned INTEGER NOT NULL DEFAULT 0
  ) STRICT;
  CREATE TABLE friends (                          -- 一对朋友存两行
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    friend_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    since INTEGER NOT NULL, hides_mine INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (user_id, friend_id)
  ) STRICT;
  CREATE INDEX friends_friend ON friends(friend_id);
  CREATE TABLE friend_requests (
    from_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    to_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    at INTEGER NOT NULL, PRIMARY KEY (from_id, to_id)
  ) STRICT;
  CREATE INDEX friend_requests_to ON friend_requests(to_id);
  CREATE TABLE mutes (
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    muted_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE, PRIMARY KEY (user_id, muted_id)
  ) STRICT;
  CREATE INDEX mutes_muted ON mutes(muted_id);
  CREATE TABLE blocks (
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    blocked_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE, PRIMARY KEY (user_id, blocked_id)
  ) STRICT;
  CREATE INDEX blocks_blocked ON blocks(blocked_id);
  CREATE TABLE posts (
    id TEXT PRIMARY KEY, user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    at INTEGER NOT NULL UNIQUE,                   -- 翻页的游标，所以不能有两条相同
    visible_at INTEGER NOT NULL,                  -- 到了这个时间别人才看得到
    text TEXT NOT NULL, card TEXT,
    scope TEXT NOT NULL CHECK (scope IN ('public', 'friends', 'only', 'except', 'self')),
    people TEXT NOT NULL DEFAULT '[]', mentions TEXT NOT NULL DEFAULT '[]',
    state TEXT NOT NULL DEFAULT 'ok' CHECK (state IN ('ok', 'hidden'))
  ) STRICT;
  CREATE INDEX posts_scope ON posts(scope, at);
  CREATE INDEX posts_user ON posts(user_id, at);
  CREATE TABLE deleted_posts (                    -- 删掉的编号。手机上没更新的草稿再发过来时，不能又公开出去
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    id TEXT NOT NULL, PRIMARY KEY (user_id, id)
  ) STRICT;
  CREATE TABLE post_photos (
    post_id TEXT NOT NULL REFERENCES posts(id) ON DELETE CASCADE, idx INTEGER NOT NULL,
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,   -- 图片在谁的 blobs 里
    sha TEXT NOT NULL, thumb TEXT NOT NULL, w INTEGER NOT NULL, h INTEGER NOT NULL,
    PRIMARY KEY (post_id, idx)
  ) STRICT;
  CREATE INDEX post_photos_sha ON post_photos(user_id, sha);
  CREATE INDEX post_photos_thumb ON post_photos(user_id, thumb);
  CREATE TABLE likes (
    post_id TEXT NOT NULL REFERENCES posts(id) ON DELETE CASCADE,
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    at INTEGER NOT NULL, PRIMARY KEY (post_id, user_id)
  ) STRICT;
  CREATE INDEX likes_user ON likes(user_id);
  CREATE TABLE comments (
    id TEXT PRIMARY KEY, post_id TEXT NOT NULL REFERENCES posts(id) ON DELETE CASCADE,
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    reply_user TEXT REFERENCES users(id) ON DELETE SET NULL,
    text TEXT NOT NULL, at INTEGER NOT NULL
  ) STRICT;
  CREATE INDEX comments_post ON comments(post_id, at);
  CREATE INDEX comments_user ON comments(user_id);
  CREATE INDEX comments_reply ON comments(reply_user);
  CREATE TABLE notices (
    id INTEGER PRIMARY KEY, user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    kind TEXT NOT NULL, actor_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    post_id TEXT REFERENCES posts(id) ON DELETE CASCADE, comment_id TEXT REFERENCES comments(id) ON DELETE CASCADE,
    at INTEGER NOT NULL, read INTEGER NOT NULL DEFAULT 0, UNIQUE (user_id, at)
  ) STRICT;
  CREATE INDEX notices_actor ON notices(actor_id);
  CREATE INDEX notices_post ON notices(post_id);
  CREATE INDEX notices_comment ON notices(comment_id);
  CREATE TABLE reports (
    id INTEGER PRIMARY KEY, reporter_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    post_id TEXT REFERENCES posts(id) ON DELETE CASCADE, comment_id TEXT REFERENCES comments(id) ON DELETE CASCADE,
    person_id TEXT REFERENCES users(id) ON DELETE CASCADE,
    reason TEXT NOT NULL, text TEXT NOT NULL, at INTEGER NOT NULL, handled INTEGER NOT NULL DEFAULT 0
  ) STRICT;
  CREATE INDEX reports_reporter ON reports(reporter_id);
  CREATE INDEX reports_post ON reports(post_id);
  CREATE INDEX reports_comment ON reports(comment_id);
  CREATE INDEX reports_person ON reports(person_id);
  `,
  `
  CREATE TABLE shared_routines (                  -- 给好友看的训练模板，关掉就删
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    id TEXT NOT NULL,                             -- 模板在手机上的编号，不同的人可能相同
    at INTEGER NOT NULL UNIQUE,                   -- 开始给好友看的时间，也是翻页的游标
    body TEXT NOT NULL, PRIMARY KEY (user_id, id)
  ) STRICT;
  -- 默认都给好友看，这里记下关掉的；id 是 * 的那行表示全部关掉。退回第 3 版时留着这张表，免得以后再升级时把关掉的又打开
  CREATE TABLE IF NOT EXISTS hidden_routines (
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE, id TEXT NOT NULL, at INTEGER NOT NULL, PRIMARY KEY (user_id, id)
  ) STRICT, WITHOUT ROWID;
  CREATE TABLE favorite_routines (                -- 收藏的好友模板，对方关掉就跟着没了
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE, owner_id TEXT NOT NULL, id TEXT NOT NULL, at INTEGER NOT NULL,
    PRIMARY KEY (user_id, owner_id, id), FOREIGN KEY (owner_id, id) REFERENCES shared_routines(user_id, id) ON DELETE CASCADE
  ) STRICT, WITHOUT ROWID;
  CREATE INDEX favorite_routines_shared ON favorite_routines (owner_id, id);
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
