import assert from "node:assert/strict";
import { execFile } from "node:child_process";
import { copyFileSync, cpSync, existsSync, mkdirSync, mkdtempSync, readdirSync, renameSync, rmSync, statSync, writeFileSync } from "node:fs";
import { connect } from "node:net";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { DatabaseSync } from "node:sqlite";
import { after, before, test } from "node:test";
import { promisify } from "node:util";
import { instanceOf, openDB } from "../src/db.ts";
import { sha, startApp } from "./helpers.ts";

let s: Awaited<ReturnType<typeof startApp>>;
before(async () => { s = await startApp(); });
after(() => s.close());

const put = (token: string, data: Buffer<ArrayBuffer>, name = sha(data), kind = "exercise") => s.call("PUT", `/v1/blobs/${name}?kind=${kind}`, { token, raw: data });
const optional = (token: string, ...kinds: string[]) => s.call("PUT", "/v1/me/optional", { token, body: { kinds } });
const ids = (page: { body: { records: { id: string }[] } }) => page.body.records.map((r) => r.id);
// 不能用同步的：服务器在同一个进程里，电脑忙时会卡到连接超时
const backup = (target: string, days = "", dataDir = s.dataDir) => promisify(execFile)(process.execPath, [join(import.meta.dirname, "../src/backup.ts"), target], { env: { ...process.env, DATA_DIR: dataDir, BACKUP_DAYS: days }, cwd: target });
const me = async (token: string) => (await s.call("GET", "/v1/me", { token })).body;

/** 记账的空间要和实际占用一致 */
function actualBytes(user: string): number {
  const db = new DatabaseSync(join(s.dataDir, "gymgang.db"), { readOnly: true });
  const n = (sql: string) => (db.prepare(sql).get(user) as { n: number }).n;
  const total = n("SELECT coalesce(sum(length(CAST(coalesce(body,'') AS BLOB))+200),0) AS n FROM records WHERE user_id=?") + n("SELECT coalesce(sum(bytes),0) AS n FROM blobs WHERE user_id=?");
  db.close();
  return total;
}

test("写入、增量拉取、修改、删除", async () => {
  const t = await s.login("basic");
  const first = await s.push(t, { id: "a", body: '{"名":"卧推"}' }, { id: "b", body: "{}" });
  assert.deepEqual(first.body.results.map((r: { rev: number }) => r.rev), [1, 2]);
  const all = (await s.pull(t)).body;
  assert.deepEqual(all.records.map((r: { id: string; body: string }) => [r.id, r.body]), [["a", '{"名":"卧推"}'], ["b", "{}"]]);
  assert.deepEqual([all.next, all.more], [2, false]);
  await s.push(t, { id: "a", base: 1, body: null });
  const delta = (await s.pull(t, 2)).body;
  assert.deepEqual(delta.records.map((r: { id: string; body: null; rev: number }) => [r.id, r.body, r.rev]), [["a", null, 3]]);
  assert.deepEqual((await s.pull(t)).body.records.map((r: { id: string; body: string | null }) => [r.id, r.body]), [["b", "{}"], ["a", null]], "从头拉取也要知道删过什么");
  assert.equal((await s.push(t, { id: "never", body: null })).body.results[0].status, "ok");
  assert.deepEqual(ids(await s.pull(t)), ["b", "a"], "云端没有过的不留删除标记");
});

test("旧版本上的修改返回冲突，不覆盖；重复发送同样的内容算成功", async () => {
  const t = await s.login("conflict");
  await s.push(t, { id: "a", body: "1" });
  assert.equal((await s.push(t, { id: "a", base: 1, body: "2" })).body.results[0].rev, 2);
  const conflict = (await s.push(t, { id: "a", base: 1, body: "3" })).body.results[0];
  assert.deepEqual([conflict.status, conflict.record.rev, conflict.record.body], ["conflict", 2, "2"], "带回云端的版本");
  assert.deepEqual((await s.push(t, { id: "a", base: 1, body: "2" })).body.results[0], { kind: "workout", id: "a", status: "ok", rev: 2 });
  assert.equal((await s.push(t, { id: "a", base: 0, body: "9" })).body.results[0].status, "conflict", "两台设备各自新建了同一条");
  assert.equal((await s.pull(t)).body.records[0].body, "2");
  await s.push(t, { id: "a", base: 2, body: null });
  const gone = (await s.push(t, { id: "a", base: 0, body: "new" })).body.results[0];
  assert.deepEqual([gone.status, gone.record.rev, gone.record.body], ["conflict", 3, null], "删掉的记录也能被发现");
  assert.equal((await s.push(t, { id: "a", base: 3, body: "new" })).body.results[0].rev, 4);
});

test("看不到也改不到别人的数据和图片", async () => {
  const a = await s.login("alice"), b = await s.login("bob"), image = Buffer.from("alice photo");
  await s.push(a, { id: "same", body: "A" });
  await s.push(b, { id: "same", body: "B" });
  await put(a, image);
  assert.equal((await s.pull(a)).body.records[0].body, "A");
  assert.equal((await s.call("GET", `/v1/blobs/${sha(image)}`, { token: b })).status, 404);
  assert.deepEqual((await s.call("POST", "/v1/blobs/missing", { token: b, body: { shas: [sha(image)] } })).body.missing, [sha(image)], "不透露别人传过");
  assert.equal((await s.push(b, { id: "x", kind: "exercise", body: "{}", blobs: [sha(image)] })).body.results[0].status, "missing_blobs");
});

test("图片：先传图再写记录，没人用了就删掉", async () => {
  const t = await s.login("blobs"), one = Buffer.from("one"), two = Buffer.from("two"), user = (await me(t)).id;
  const files = () => readdirSync(join(s.dataDir, "blobs", user)).sort();
  assert.equal((await s.push(t, { kind: "exercise", id: "e", body: "{}", blobs: [sha(one)] })).body.results[0].status, "missing_blobs");
  assert.equal((await put(t, one)).status, 200);
  assert.equal((await put(t, one)).status, 200, "重复上传没关系");
  assert.equal((await put(t, two, sha(one))).status, 400, "内容和名字对不上");
  await s.push(t, { kind: "exercise", id: "e", body: "{}", blobs: [sha(one)] }, { kind: "exercise", id: "f", body: "{}", blobs: [sha(one)] });
  assert.equal(String((await s.call("GET", `/v1/blobs/${sha(one)}`, { token: t })).body), "one");
  await s.push(t, { kind: "exercise", id: "e", base: 1, body: null });
  assert.deepEqual(files(), [sha(one)], "还有一条在用");
  await put(t, two);
  await s.push(t, { kind: "exercise", id: "f", base: 2, body: "{}", blobs: [sha(two)] });
  assert.deepEqual(files(), [sha(two)]);
  assert.equal((await me(t)).bytes, actualBytes(user));
});

test("敏感分类要先同意；关掉后云端抹掉，别的设备不会收到删除", async () => {
  const t = await s.login("optional"), image = Buffer.from("photo"), user = (await me(t)).id;
  assert.deepEqual((await s.push(t, { kind: "cycle", id: "c", body: "{}" }, { id: "w0", body: "{}" })).body.results.map((r: { status: string }) => r.status), ["kind_disabled", "ok"], "不影响同一批里的其他内容");
  assert.equal((await put(t, image, sha(image), "photo")).body.error.code, "kind_disabled", "没同意就不能传照片");
  await s.call("PUT", "/v1/me/optional", { token: t, body: { kinds: ["photo", "cycle"] } });
  await put(t, image, sha(image), "photo");
  const orphan = Buffer.from("还没写进记录的照片");
  await put(t, orphan, sha(orphan), "photo");
  await s.push(t, { kind: "cycle", id: "c", body: "{}" }, { kind: "photo", id: "p", body: "{}", blobs: [sha(image)] }, { id: "w", body: "{}" });
  const { next, grants } = (await s.pull(t)).body;
  await s.call("PUT", "/v1/me/optional", { token: t, body: { kinds: ["cycle"] } });
  assert.deepEqual(readdirSync(join(s.dataDir, "blobs", user)), [], "没被记录引用的也立即删掉");
  const delta = (await s.pull(t, next)).body;
  assert.deepEqual([delta.records, delta.grants], [[], { cycle: grants.cycle }]);
  assert.deepEqual(ids(await s.pull(t)), ["w0", "c", "w"]);
  await optional(t, "cycle", "photo");
  const again = (await s.pull(t)).body.grants;
  assert.equal(again.cycle, grants.cycle);
  assert.notEqual(again.photo, grants.photo, "关了再开，设备要能看出来云端是空的");
  assert.equal((await me(t)).bytes, actualBytes(user));
  assert.equal((await s.call("PUT", "/v1/me/optional", { token: t, body: { kinds: ["workout"] } })).status, 400);
});

test("旧版数据库可以原地使用和备份", async (t) => {
  const dir = mkdtempSync(join(tmpdir(), "gymgang-upgrade-"));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const original = openDB(dir), instance = instanceOf(original);
  original.close();
  renameSync(join(dir, "gymgang.db"), join(dir, "liftlog.db"));
  const reopened = openDB(dir);
  assert.equal(instanceOf(reopened), instance);
  reopened.close();
  const target = join(dir, "backups");
  mkdirSync(target);
  await backup(target, "7", dir);
  assert.equal(readdirSync(join(target, "db")).filter((file) => file.endsWith(".db")).length, 1);
  assert.ok(!existsSync(join(dir, "gymgang.db")));
});

test("备份：图片齐全，换了编号，恢复后设备能发现", async () => {
  const t = await s.login("backup"), image = Buffer.from("in backup"), user = (await me(t)).id;
  await put(t, image);
  await s.push(t, { kind: "exercise", id: "e", body: "{}", blobs: [sha(image)] });
  const { instance, seq } = (await s.pull(t)).body;
  assert.equal(seq, 1);
  const target = mkdtempSync(join(tmpdir(), "gymgang-backup-"));
  await backup(target);
  const folder = mkdtempSync(join(tmpdir(), "gymgang-restore-"));
  copyFileSync(join(target, "db", readdirSync(join(target, "db"))[0]!), join(folder, "gymgang.db"));
  cpSync(join(target, "blobs"), join(folder, "blobs"), { recursive: true });
  // 留下上次没清完的文件
  mkdirSync(join(folder, "blobs", "nobody"));
  writeFileSync(join(folder, "blobs", "nobody", "x"), "");
  writeFileSync(join(folder, "blobs", user, ".temp"), "");
  const restored = await startApp({ dataDir: folder });
  await restored.app.sync.cleanFiles();
  assert.deepEqual([existsSync(join(folder, "blobs", "nobody")), readdirSync(join(folder, "blobs", user))], [false, [sha(image)]]);
  const page = (await restored.pull(t)).body;
  assert.deepEqual([page.records.length, page.seq], [1, 1]);
  assert.notEqual(page.instance, instance);
  await restored.close();
  for (const f of [target, folder]) rmSync(f, { recursive: true, force: true });
});

test("备份：图片只存一份，删掉的留到用得到它的数据库过期", async () => {
  const t = await s.login("backup-prune"), kept = Buffer.from("kept"), gone = Buffer.from("gone"), user = (await me(t)).id;
  const target = mkdtempSync(join(tmpdir(), "gymgang-backup-")), dbs = join(target, "db"), stored = () => readdirSync(join(target, "blobs", user)).sort();
  await put(t, kept);
  await put(t, gone);
  await s.push(t, { kind: "exercise", id: "a", body: "{}", blobs: [sha(kept)] }, { kind: "exercise", id: "b", body: "{}", blobs: [sha(gone)] });
  await backup(target);
  assert.equal(statSync(join(target, "blobs", user, sha(kept))).ino, statSync(join(s.dataDir, "blobs", user, sha(kept))).ino, "同一块磁盘上不多占空间");
  await s.push(t, { kind: "exercise", id: "b", base: 2, body: null });
  assert.equal(existsSync(join(s.dataDir, "blobs", user, sha(gone))), false);
  // 上次中断留下的
  writeFileSync(join(dbs, "2026-01-01T00-00-00.000Z.db.part"), "");
  writeFileSync(join(target, "blobs", user, `${sha(gone)}.part`), "");
  const [first] = readdirSync(dbs).filter((f) => f.endsWith(".db"));
  await backup(target);
  assert.deepEqual([readdirSync(dbs).length, stored()], [2, [sha(kept), sha(gone)].sort()], "旧数据库还要用");
  const daysAgo = (n: number) => `${new Date(Date.now() - n * 86_400_000).toISOString().replaceAll(":", "-")}.db`;
  const nearly = daysAgo(6.9), expired = daysAgo(7.1);
  renameSync(join(dbs, first!), join(dbs, nearly));
  await backup(target, "7");
  assert.ok(existsSync(join(dbs, nearly)) && stored().length === 2, "还没到期");
  renameSync(join(dbs, nearly), join(dbs, expired));
  await backup(target, "7");
  assert.deepEqual([existsSync(join(dbs, expired)), stored()], [false, [sha(kept)]]);
  // 账号注销后，数据库全部过期时整个文件夹都没了
  await s.call("DELETE", "/v1/me", { token: t });
  for (const [i, f] of readdirSync(dbs).entries()) renameSync(join(dbs, f), join(dbs, daysAgo(8 + i)));
  await backup(target, "7");
  assert.deepEqual([readdirSync(dbs).length, existsSync(join(target, "blobs", user))], [1, false]);
  await assert.rejects(backup(target, "0"));
  rmSync(target, { recursive: true, force: true });
});

test("图片文件意外丢失：读取返回 404，设备可以补传", async () => {
  const t = await s.login("lost"), image = Buffer.from("lost image"), user = (await me(t)).id, path = `/v1/blobs/${sha(image)}`;
  await put(t, image);
  await s.push(t, { kind: "exercise", id: "e", body: "{}", blobs: [sha(image)] });
  rmSync(join(s.dataDir, "blobs", user, sha(image)));
  assert.equal((await s.call("GET", path, { token: t })).status, 404);
  assert.deepEqual((await s.call("POST", "/v1/blobs/missing", { token: t, body: { shas: [sha(image)] } })).body.missing, [sha(image)]);
  await put(t, image);
  assert.equal(String((await s.call("GET", path, { token: t })).body), "lost image");
  assert.equal((await me(t)).bytes, actualBytes(user));
});

test("下载到一半断开，不会漏关文件", async () => {
  const t = await s.login("abort"), image = Buffer.alloc(900_000, 7), port = Number(new URL(s.base).port);
  await put(t, image);
  const openFiles = () => readdirSync("/dev/fd").length, before = openFiles();
  for (let i = 0; i < 60; i++) {
    const socket = connect(port, "127.0.0.1");
    socket.on("error", () => {});
    socket.write(`GET /v1/blobs/${sha(image)} HTTP/1.1\r\nhost: x\r\nauthorization: Bearer ${t}\r\n\r\n`);
    // 有的一发出去就断，有的收到一点再断
    if (i % 2) await new Promise((done) => socket.once("data", done)); else await new Promise((done) => setTimeout(done, i % 5));
    socket.destroy();
  }
  await new Promise((done) => setTimeout(done, 100));
  assert.ok(openFiles() < before + 10, `打开的文件从 ${before} 变成 ${openFiles()}`);
  assert.equal((await s.call("GET", `/v1/blobs/${sha(image)}`, { token: t })).status, 200);
});

test("关闭照片的同时补传同一批照片，留下的记录都有文件", async () => {
  const t = await s.login("race"), user = (await me(t)).id;
  const images = Array.from({ length: 40 }, (_, i) => Buffer.from(`race ${i}`));
  for (let round = 0; round < 3; round++) {
    await optional(t, "photo");
    for (const image of images) await put(t, image, sha(image), "photo");
    await s.push(t, ...images.map((image, i) => ({ kind: "photo", id: `p${i}`, body: `${round}`, blobs: [sha(image)] })));
    await Promise.all([optional(t), optional(t, "photo"), ...images.slice(0, 12).map((image) => put(t, image, sha(image), "photo"))]);
    const db = new DatabaseSync(join(s.dataDir, "gymgang.db"), { readOnly: true });
    const rows = (db.prepare("SELECT sha FROM blobs WHERE user_id = ? ORDER BY sha").all(user) as { sha: string }[]).map((b) => b.sha);
    db.close();
    assert.deepEqual(readdirSync(join(s.dataDir, "blobs", user)).sort(), rows, "数据库和文件夹要一致");
    assert.equal((await me(t)).bytes, actualBytes(user));
    await optional(t);
  }
});

test("同一个用户同时写太多会被拒绝，别人不受影响", async () => {
  const t = await s.login("greedy"), other = await s.login("polite"), port = Number(new URL(s.base).port);
  // 声明了内容却一直不发完
  const sockets = Array.from({ length: 2 }, () => {
    const socket = connect(port, "127.0.0.1");
    socket.write(`POST /v1/sync HTTP/1.1\r\nhost: x\r\nauthorization: Bearer ${t}\r\ncontent-length: 1000\r\n\r\n{`);
    return socket;
  });
  await new Promise((done) => setTimeout(done, 100));
  assert.equal((await s.push(t, { id: "a", body: "" })).status, 429);
  assert.equal((await s.push(other, { id: "a", body: "" })).status, 200);
  for (const socket of sockets) socket.destroy();
  await new Promise((done) => setTimeout(done, 100));
  assert.equal((await s.push(t, { id: "a", body: "" })).status, 200, "断开后恢复");
});

test("分页拉取不重不漏", async () => {
  const t = await s.login("pages");
  for (let p = 0; p < 3; p++) await s.push(t, ...Array.from({ length: 450 }, (_, i) => ({ id: `r${p}-${i}`, body: "{}" })));
  const ids: string[] = [];
  let since = 0, pages = 0;
  for (;;) {
    const page = (await s.pull(t, since)).body;
    ids.push(...page.records.map((r: { id: string }) => r.id));
    since = page.next;
    pages++;
    if (!page.more) break;
  }
  assert.deepEqual([ids.length, new Set(ids).size, pages], [1350, 1350, 3]);
});

test("超出空间时放不下的不写入，其余照常，删除仍然可以", async () => {
  const t = await s.login("quota"), big = "x".repeat(600_000);
  await s.push(t, { id: "a", body: big });
  const full = await s.push(t, { id: "b", body: "1" }, { id: "c", body: big });
  assert.deepEqual(full.body.results.map((r: { status: string }) => r.status), ["ok", "quota_exceeded"]);
  assert.deepEqual(ids(await s.pull(t)), ["a", "b"]);
  for (let i = 0; i < 10; i++) assert.deepEqual((await put(t, Buffer.alloc(500_000, i))).body.error.code, "quota_exceeded", "每次都要能看到原因");
  const many = await Promise.all(Array.from({ length: 10 }, (_, i) => put(t, Buffer.alloc(100_000, i))));
  assert.equal(many.filter((r) => r.status === 200).length, 3, "同时上传也不能超");
  assert.equal((await s.push(t, { id: "a", base: 1, body: null })).body.results[0].status, "ok");
  const user = (await me(t)).id;
  assert.equal((await me(t)).bytes, actualBytes(user));
  const small = { id: "", base: 0, body: "" }, before = (await me(t)).bytes;
  await s.push(t, { ...small, id: "s1" }, { ...small, id: "s2" });
  assert.equal((await me(t)).bytes - before, 400, "空记录也占空间");
});

test("格式不对的请求被拒绝，服务器不会出错", async () => {
  const t = await s.login("bad");
  const bad = [{ id: "../x", body: "" }, { id: "a", kind: "nope" }, { id: "a", base: -1 }, { id: "a", base: 1.5 }, { id: "a", at: "x" }, { id: "a", body: 5 }, { id: "a", body: "", blobs: ["../../etc"] }];
  for (const change of bad) assert.equal((await s.push(t, change)).status, 400, JSON.stringify(change));
  assert.equal((await s.push(t, { id: "a", body: "" }, { id: "a", body: "" })).status, 400, "同一条出现两次");
  assert.equal((await s.call("POST", "/v1/sync", { token: t, raw: Buffer.from("{") })).status, 400);
  assert.equal((await s.call("POST", "/v1/sync", { token: t, raw: Buffer.from("null") })).status, 400);
  assert.equal((await put(t, Buffer.from("x"), undefined, "workout")).status, 400);
  assert.equal((await s.call("GET", "/v1/sync?since=abc", { token: t })).status, 400);
  assert.equal((await s.call("GET", "/v1/blobs/..%2F..%2Fgymgang.db", { token: t })).status, 404);
  assert.equal((await s.call("GET", "/nope")).status, 404);
  assert.equal((await s.call("PATCH", "/v1/me", { token: t })).status, 405);
});

test("时钟快的设备不能写入未来的时间", async () => {
  const t = await s.login("clock");
  await s.push(t, { id: "a", at: Date.now() + 1e10, body: "" });
  assert.ok((await s.pull(t)).body.records[0].at <= Date.now());
});

test("注销后图片文件也没了；没用上的图片过一天清掉", async () => {
  const t = await s.login("cleanup"), user = (await me(t)).id;
  await put(t, Buffer.from("orphan"));
  await s.app.sync.sweep();
  assert.equal(readdirSync(join(s.dataDir, "blobs", user)).length, 1);
  await s.app.sync.sweep(Date.now() + 2 * 86_400_000);
  assert.equal(readdirSync(join(s.dataDir, "blobs", user)).length, 0);
  assert.equal((await me(t)).bytes, 0);
  await put(t, Buffer.from("x"));
  await s.call("DELETE", "/v1/me", { token: t });
  assert.equal(existsSync(join(s.dataDir, "blobs", user)), false);
});
