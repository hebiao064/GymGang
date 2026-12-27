// 用法：npm run backup -- 目标文件夹。服务器运行时也可以执行
import { copyFileSync, existsSync, mkdirSync, readdirSync } from "node:fs";
import { join } from "node:path";
import { DatabaseSync } from "node:sqlite";

if (existsSync(".env")) process.loadEnvFile(".env");
const source = process.env.DATA_DIR ?? "./data", target = process.argv[2];
if (!target) throw new Error("请写明备份到哪个文件夹");
const folder = join(target, new Date().toISOString().replaceAll(":", "-"));
mkdirSync(folder, { recursive: true, mode: 0o700 });
// 图片内容不会变，只会增减。数据库前后各复制一次，这期间新增和删除的都不会漏
function copyBlobs(): void {
  const from = join(source, "blobs"), to = join(folder, "blobs");
  if (!existsSync(from)) return;
  for (const user of readdirSync(from)) {
    mkdirSync(join(to, user), { recursive: true, mode: 0o700 });
    for (const name of existsSync(join(from, user)) ? readdirSync(join(from, user)) : []) {
      if (name.startsWith(".") || existsSync(join(to, user, name))) continue;
      // 服务器正在运行，列出来之后可能刚好被删掉
      try { copyFileSync(join(from, user, name), join(to, user, name)); } catch (error) { if ((error as NodeJS.ErrnoException).code !== "ENOENT") throw error; }
    }
  }
}
copyBlobs();
const file = join(folder, "liftlog.db"), db = new DatabaseSync(join(source, "liftlog.db"));
db.prepare("VACUUM INTO ?").run(file);
db.close();
copyBlobs();
// 换一个编号，用这份备份恢复后，各台设备会重新核对，补上备份之后的内容
const copy = new DatabaseSync(file);
copy.exec("UPDATE meta SET value = lower(hex(randomblob(8))) WHERE key = 'instance'");
copy.close();
console.log(`已备份到 ${folder}`);
