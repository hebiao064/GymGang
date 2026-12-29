import { createHash, randomBytes } from "node:crypto";
import type { DB } from "./db.ts";

// 处理举报时看照片用的临时网址。服务器上没有屏幕，也不能登录别人的账号，只能这样看。
// 只有能在服务器上运行 moderate.ts 的人才能生成；一小时后失效，数据库里只存哈希。

const HOUR = 3_600_000;
type Picture = { user: string; sha: string };
const keyOf = (token: string) => `review:${createHash("sha256").update(token).digest("hex")}`;

/** 返回网址里的那一段。没有图片就不生成 */
export function createReview(db: DB, pictures: Picture[]): string | undefined {
  if (!pictures.length) return undefined;
  const token = randomBytes(24).toString("base64url");
  db.prepare("INSERT INTO meta VALUES (?, ?)").run(keyOf(token), JSON.stringify({ until: Date.now() + HOUR, pictures }));
  return `/review/${token}`;
}

export function reviewed(db: DB, token: string): Picture[] | undefined {
  const row = db.prepare("SELECT value FROM meta WHERE key = ?").get(keyOf(token)) as { value: string } | undefined;
  const { until, pictures } = row ? JSON.parse(row.value) as { until: number; pictures: Picture[] } : { until: 0, pictures: [] };
  return until > Date.now() ? pictures : undefined;
}

export function sweepReviews(db: DB): void { db.prepare("DELETE FROM meta WHERE key LIKE 'review:%' AND json_extract(value, '$.until') <= ?").run(Date.now()); }
