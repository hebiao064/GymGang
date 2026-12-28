// 用法：node src/moderate.ts [命令]。服务器运行时也可以执行
//   list                 还没处理的举报
//   hide、restore 动态   隐藏、恢复。恢复后，之前的举报不再算数
//   delete 动态或评论
//   ban、unban 用户      禁止发动态和评论，已经公开的动态也一起隐藏；解除后动态要一条条恢复
//   done 举报            看过了，不用处理
import { existsSync } from "node:fs";
import { databasePath, openDB } from "./db.ts";
import { WordFilter } from "./filter.ts";
import { Moments } from "./moments.ts";

if (existsSync(".env")) process.loadEnvFile(".env");
const dataDir = process.env.DATA_DIR ?? "./data", [command = "list", id = ""] = process.argv.slice(2);
if (!existsSync(databasePath(dataDir))) throw new Error(`${dataDir} 里没有数据库`);
const db = openDB(dataDir), change = (sql: string) => Number(db.prepare(sql).run(id).changes);

function list(): string {
  type Row = { id: number; at: number; reason: string; note: string; post_id: string | null; comment_id: string | null; target_id: string; name: string; text: string; state: string | null; people: number };
  const rows = db.prepare(`SELECT r.id, r.at, r.reason, r.text AS note, r.post_id, r.comment_id, u.user_id AS target_id, u.name, coalesce(p.text, c.text, '') AS text, p.state,
      (SELECT count(DISTINCT reporter_id) FROM reports o WHERE o.handled = 0 AND o.post_id IS r.post_id AND o.comment_id IS r.comment_id AND o.person_id IS r.person_id) AS people
    FROM reports r LEFT JOIN posts p ON p.id = r.post_id LEFT JOIN comments c ON c.id = r.comment_id LEFT JOIN profiles u ON u.user_id = coalesce(p.user_id, c.user_id, r.person_id)
    WHERE r.handled = 0 ORDER BY r.at`).all() as Row[];
  return rows.map((r) => [
    `举报 ${r.id}  ${new Date(r.at).toISOString()}  ${r.reason}${r.note && `：${r.note}`}  共 ${r.people} 人举报`,
    `  ${r.post_id ? `动态 ${r.post_id}${r.state === "hidden" ? "（已隐藏）" : ""}` : r.comment_id ? `评论 ${r.comment_id}` : "个人"}，来自 ${r.name || "没填名字"}（用户 ${r.target_id}）`,
    ...(r.text ? [`  ${r.text.replaceAll("\n", " ")}`] : []),
  ].join("\n")).join("\n") || "没有要处理的举报";
}

function remove(): number {
  const owner = (db.prepare("SELECT user_id FROM posts WHERE id = ?").get(id) as { user_id: string } | undefined)?.user_id;
  if (!owner) return change("DELETE FROM comments WHERE id = ?");
  new Moments(db, new WordFilter(dataDir)).remove(owner, id);
  return 1;
}

const handle = (column: string) => change(`UPDATE reports SET handled = 1 WHERE ${column} = ?`);
const commands: Record<string, () => number> = {
  hide: () => { const n = change("UPDATE posts SET state = 'hidden' WHERE id = ?"); handle("post_id"); return n; },
  restore: () => { const n = change("UPDATE posts SET state = 'ok' WHERE id = ?"); handle("post_id"); return n; },
  delete: remove,
  ban: () => { const n = change("UPDATE profiles SET banned = 1 WHERE user_id = ?"); change("UPDATE posts SET state = 'hidden' WHERE scope = 'public' AND user_id = ?"); handle("person_id"); return n; },
  unban: () => change("UPDATE profiles SET banned = 0 WHERE user_id = ?"),
  done: () => handle("id"),
};

if (command === "list") console.log(list());
else if (!commands[command] || !id) throw new Error("用法见 src/moderate.ts 开头");
else if (commands[command]()) console.log("好了");
else { console.log("没有找到"); process.exitCode = 1; }
db.close();
