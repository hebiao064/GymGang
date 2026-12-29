// 用法：node src/moderate.ts [命令]。服务器运行时也可以执行
//   list                  还没处理的举报，等得最久的在前
//   show 编号             动态、评论或用户的全文和举报；有图片时给一个一小时内有效的网址
//   hide、restore 动态    隐藏、恢复。恢复后，之前的举报不再算数
//   delete 动态或评论
//   ban、unban 用户       不能再发动态、评论和模板，也不能改名字、加朋友；TA 的东西别人都看不到。解除后都回来
//   clear-name、clear-avatar 用户   名字换成编号、去掉头像
//   done 编号             看过了，不用处理。动态、评论、用户的编号都行
//   block、allow 词       加一个屏蔽词，或一个不该拦的词。马上生效
//   try 一句话            看看这句话能不能发
import { appendFileSync, existsSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { databasePath, openDB, transaction } from "./db.ts";
import { ADDED, WordFilter } from "./filter.ts";
import { Moments } from "./moments.ts";
import { createReview } from "./review.ts";

if (existsSync(".env")) process.loadEnvFile(".env");
const dataDir = process.env.DATA_DIR ?? "./data", [command = "list", ...rest] = process.argv.slice(2), id = rest.join(" ").trim();
if (!existsSync(databasePath(dataDir))) throw new Error(`${dataDir} 里没有数据库`);
const db = openDB(dataDir), filter = new WordFilter(dataDir), moments = new Moments(db, filter);
const change = (sql: string) => Number(db.prepare(sql).run(id).changes);
const one = <T>(sql: string) => db.prepare(sql).get(id) as T | undefined;

/** 远程执行时最多只能看到 4096 个字节，所以一次不列太多，长的也截短 */
const SHOWN = 8, HOUR = 3_600_000;
const short = (text: string, max: number) => { const all = [...text.replaceAll(/\s+/g, " ")]; return all.length > max ? `${all.slice(0, max).join("")}…` : all.join(""); };
const ago = (at: number) => { const hours = Math.floor((Date.now() - at) / HOUR); return `${hours ? `${hours} 小时前` : "不到 1 小时前"}${hours >= 24 ? "，超过一天了" : ""}`; };

type Target = { at: number; people: number; reasons: string; post_id: string | null; comment_id: string | null; person_id: string | null };
type Post = { user_id: string; name: string; text: string; card: string | null; scope: string; state: string };
type Comment = { user_id: string; name: string; text: string; post_id: string };
type Profile = { name: string; avatar: string | null; banned: number };
const findPost = (which: string) => db.prepare("SELECT p.*, a.name FROM posts p JOIN profiles a ON a.user_id = p.user_id WHERE p.id = ?").get(which) as Post | undefined;
const findComment = (which: string) => db.prepare("SELECT c.*, a.name FROM comments c JOIN profiles a ON a.user_id = c.user_id WHERE c.id = ?").get(which) as Comment | undefined;
const findProfile = (which: string) => db.prepare("SELECT name, avatar, banned FROM profiles WHERE user_id = ?").get(which) as Profile | undefined;
const by = (name: string, user: string) => `${name || "没填名字"}（用户 ${user}${findProfile(user)?.banned ? "，已禁止" : ""}）`;
const photosOf = (post: string) => Number((db.prepare("SELECT count(*) AS n FROM post_photos WHERE post_id = ?").get(post) as { n: number }).n);

function list(): string {
  const all = db.prepare(`SELECT min(at) AS at, count(DISTINCT reporter_id) AS people, group_concat(DISTINCT reason) AS reasons, post_id, comment_id, person_id
    FROM reports WHERE handled = 0 GROUP BY post_id, comment_id, person_id ORDER BY 1`).all() as Target[];
  if (!all.length) return "没有要处理的举报";
  const lines = all.slice(0, SHOWN).map((t) => {
    const post = t.post_id && findPost(t.post_id), comment = t.comment_id && findComment(t.comment_id), person = t.person_id && findProfile(t.person_id);
    const what = post ? `动态 ${t.post_id}${post.state === "hidden" ? "（已隐藏）" : ""}，来自 ${by(post.name, post.user_id)}`
      : comment ? `评论 ${t.comment_id}，来自 ${by(comment.name, comment.user_id)}` : `个人 ${by(person ? person.name : "", t.person_id ?? "")}`;
    const photos = post ? photosOf(t.post_id!) : 0, text = post ? post.text : comment ? comment.text : "";
    return [`${ago(t.at)}  ${t.reasons}  ${t.people} 人举报`, `  ${what}`, ...(text || photos ? [`  ${[short(text, 60), photos && `[${photos} 张照片]`].filter(Boolean).join(" ")}`] : [])].join("\n");
  });
  return [...lines, `一共 ${all.length} 件${all.length > SHOWN ? `，先列等得最久的 ${SHOWN} 件` : ""}。看全文和照片：show 编号`].join("\n");
}

function show(): string | undefined {
  const post = findPost(id), comment = findComment(id), person = findProfile(id);
  const lines: string[] = [];
  let pictures: { user: string; sha: string }[] = [];
  if (post) {
    const card = post.card === null ? null : JSON.parse(post.card) as { name: string; exercises?: { name: string }[] };
    lines.push(`动态，来自 ${by(post.name, post.user_id)}，${post.scope === "public" ? "公开" : "不公开"}${post.state === "hidden" ? "，已隐藏" : ""}`, short(post.text, 500));
    if (card) lines.push(`训练：${short([card.name, ...(card.exercises ?? []).map((e) => e.name)].join("、"), 200)}`);
    pictures = (db.prepare("SELECT user_id AS user, sha FROM post_photos WHERE post_id = ? ORDER BY idx").all(id) as { user: string; sha: string }[]);
  } else if (comment) {
    lines.push(`评论，来自 ${by(comment.name, comment.user_id)}，在动态 ${comment.post_id} 下面`, comment.text);
  } else if (person) {
    lines.push(`用户 ${by(person.name, id)}`);
    // 只看谁都看得到的，朋友之间的不翻
    const posts = db.prepare("SELECT id, text, state FROM posts WHERE user_id = ? AND scope = 'public' ORDER BY at DESC LIMIT 5").all(id) as { id: string; text: string; state: string }[];
    for (const p of posts) lines.push(`公开动态 ${p.id}${p.state === "hidden" ? "（已隐藏）" : ""} ${short(p.text, 40)}`);
    if (person.avatar) pictures = [{ user: id, sha: person.avatar }];
  } else return undefined;
  const reports = db.prepare("SELECT at, reason, text, handled FROM reports WHERE ? IN (post_id, comment_id, person_id) ORDER BY handled, at DESC LIMIT 10").all(id) as { at: number; reason: string; text: string; handled: number }[];
  for (const r of reports) lines.push(`举报：${ago(r.at)} ${r.reason}${r.text && `：${short(r.text, 80)}`}${r.handled ? "（处理过）" : ""}`);
  const review = createReview(db, pictures);
  if (review) lines.push(`图片（一小时内有效，不要发给别人）：${process.env.SITE ?? ""}${review}`);
  return lines.filter(Boolean).join("\n");
}

function remove(): number {
  const owner = findPost(id)?.user_id;
  if (!owner) return change("DELETE FROM comments WHERE id = ?");
  moments.remove(owner, id);
  return 1;
}
function addWord(file: string): number {
  if (!id) return 0;
  const path = join(dataDir, file), old = existsSync(path) ? readFileSync(path, "utf8") : "";
  if (!old.split("\n").includes(id)) appendFileSync(path, `${old && !old.endsWith("\n") ? "\n" : ""}${id}\n`);
  return 1;
}

const handle = () => change("UPDATE reports SET handled = 1 WHERE handled = 0 AND ? IN (post_id, comment_id, person_id)");
/** 处理了的，举报也算看过了 */
const andHandle = (sql: string) => () => transaction(db, () => { const n = change(sql); handle(); return n; });
const commands: Record<string, () => number> = {
  hide: andHandle("UPDATE posts SET state = 'hidden' WHERE id = ?"),
  restore: andHandle("UPDATE posts SET state = 'ok' WHERE id = ?"),
  delete: remove,
  ban: andHandle("UPDATE profiles SET banned = 1 WHERE user_id = ?"),
  unban: () => change("UPDATE profiles SET banned = 0 WHERE user_id = ?"),
  // 留空的话，App 会把手机上的旧名字再传上来
  "clear-name": () => change("UPDATE profiles SET name = 'user-' || substr(user_id, 1, 4) WHERE user_id = ?"),
  "clear-avatar": () => {
    const avatar = one<Profile>("SELECT avatar FROM profiles WHERE user_id = ?")?.avatar;
    if (avatar) db.prepare("UPDATE blobs SET created_at = ? WHERE user_id = ? AND sha = ?").run(Date.now(), id, avatar);
    return change("UPDATE profiles SET avatar = NULL WHERE user_id = ?");
  },
  done: handle,
  block: () => addWord(ADDED.block),
  allow: () => addWord(ADDED.allow),
};

if (command === "list") console.log(list());
else if (command === "try") console.log(`广场：${filter.find("public", id) ?? "能发"}；朋友：${filter.find("friends", id) ?? "能发"}`);
else if (command === "show" ? !id : !commands[command] || !id) throw new Error("用法见 src/moderate.ts 开头");
else {
  const result = command === "show" ? show() : commands[command]!() ? "好了" : undefined;
  console.log(result ?? "没有找到");
  if (!result) process.exitCode = 1;
}
db.close();
