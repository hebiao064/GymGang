// 用法：npm run backup -- 目标文件夹。服务器运行时也可以执行
// 目标里 db/ 每次存一份数据库，blobs/ 里每张图片只存一份。
// 超过 BACKUP_DAYS 天（默认 30）的数据库会删掉，留下的数据库都用不到的图片也一起删
import { copyFileSync, existsSync, linkSync, mkdirSync, readdirSync, renameSync, rmdirSync, rmSync } from "node:fs";
import { join } from "node:path";
import { DatabaseSync } from "node:sqlite";
import { databasePath } from "./db.ts";

if (existsSync(".env")) process.loadEnvFile(".env");
const source = process.env.DATA_DIR ?? "./data", target = process.argv[2], days = Number(process.env.BACKUP_DAYS || 30);
if (!target) throw new Error("请写明备份到哪个文件夹");
if (!(days >= 1)) throw new Error("BACKUP_DAYS 要填天数，至少是 1");
const sourceDB = databasePath(source);
if (!existsSync(sourceDB)) throw new Error(`${source} 里没有数据库`);
const dbs = join(target, "db"), blobs = join(target, "blobs");
for (const folder of [dbs, blobs]) mkdirSync(folder, { recursive: true, mode: 0o700 });

const list = (folder: string) => existsSync(folder) ? readdirSync(folder) : [];
const code = (error: unknown) => (error as NodeJS.ErrnoException).code;

/** 图片内容不会变，同一块磁盘上用硬链接，不多占空间。别的磁盘先复制成临时文件，中断了也不会留下半张 */
function store(from: string, to: string): void {
  try { return linkSync(from, to); } catch (error) { if (code(error) === "ENOENT" || code(error) === "EEXIST") return; }
  const temp = `${to}.part`;
  // 服务器正在运行，列出来之后可能刚好被删掉
  try { copyFileSync(from, temp); renameSync(temp, to); } catch (error) { if (code(error) !== "ENOENT") throw error; }
}
function storeBlobs(): void {
  for (const user of list(join(source, "blobs"))) {
    mkdirSync(join(blobs, user), { recursive: true, mode: 0o700 });
    for (const name of list(join(source, "blobs", user))) {
      if (!name.startsWith(".") && !existsSync(join(blobs, user, name))) store(join(source, "blobs", user, name), join(blobs, user, name));
    }
  }
}

// 数据库前后各存一次图片，这期间新增和删除的都不会漏
storeBlobs();
const now = Date.now(), name = `${new Date(now).toISOString().replaceAll(":", "-")}.db`, temp = join(dbs, `${name}.part`);
const db = new DatabaseSync(sourceDB);
db.prepare("VACUUM INTO ?").run(temp);
db.close();
// 换一个编号，用这份备份恢复后，各台设备会重新核对，补上备份之后的内容
const copy = new DatabaseSync(temp);
copy.exec("UPDATE meta SET value = lower(hex(randomblob(8))) WHERE key = 'instance'");
copy.close();
renameSync(temp, join(dbs, name));
storeBlobs();

// 时间看文件名，不看修改时间：从别处取回来的备份，修改时间会变
const used = new Set<string>();
for (const file of readdirSync(dbs)) {
  const at = Date.parse(file.replace(/^(.{10}T\d\d)-(\d\d)-(.+)\.db$/, "$1:$2:$3"));
  if (file.includes(".db.part") || at < now - days * 86_400_000) { rmSync(join(dbs, file)); continue; }
  if (Number.isNaN(at)) continue;
  const kept = new DatabaseSync(join(dbs, file), { readOnly: true });
  for (const { user_id, sha } of kept.prepare("SELECT user_id, sha FROM blobs").iterate() as Iterable<{ user_id: string; sha: string }>) used.add(`${user_id}/${sha}`);
  kept.close();
}
for (const user of readdirSync(blobs)) {
  for (const file of readdirSync(join(blobs, user))) if (!used.has(`${user}/${file}`)) rmSync(join(blobs, user, file));
  if (!readdirSync(join(blobs, user)).length) rmdirSync(join(blobs, user));
}
console.log(`已备份到 ${join(dbs, name)}`);
