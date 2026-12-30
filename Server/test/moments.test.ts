import assert from "node:assert/strict";
import { execFile } from "node:child_process";
import { randomUUID } from "node:crypto";
import { appendFileSync, existsSync, mkdtempSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { DatabaseSync } from "node:sqlite";
import { after, before, test } from "node:test";
import { promisify } from "node:util";
import { openDB } from "../src/db.ts";
import { setBars } from "../src/moments.ts";
import { sha, startApp } from "./helpers.ts";

const DAY = 86_400_000, wait = (ms: number) => new Promise((done) => setTimeout(done, ms));
let s: Awaited<ReturnType<typeof startApp>>;
before(async () => { s = await startApp(); });
after(() => s.close());

type User = Awaited<ReturnType<typeof person>>;
/** 一个登录好、起了名字的人 */
async function person(name: string) {
  const token = await s.login(`${name}-${randomUUID()}`.slice(0, 40));
  const call = async (method: string, path: string, body?: unknown) => s.call(method, `/v1/moments/${path}`, { token, ...(body === undefined ? {} : { body }) });
  const ok = async (method: string, path: string, body?: unknown) => { const r = await call(method, path, body); assert.equal(r.status, 200, `${method} ${path} ${JSON.stringify(r.body)}`); return r.body; };
  const { profile } = await ok("PUT", "me", { name });
  const id = profile.id as string;
  const post = async (body: Record<string, unknown> = {}, postID: string = randomUUID()) => (await ok("PUT", `posts/${postID}`, { text: "练完了", scope: "public", ...body })).id as string;
  const feed = async (tab: string) => (await ok("GET", `feed?tab=${tab}&limit=50`)).posts.map((p: { id: string }) => p.id) as string[];
  const wall = async (of: { id: string }) => { const r = await call("GET", `people/${of.id}/posts`); return r.status === 200 ? r.body.posts.map((p: { id: string }) => p.id) as string[] : r.status; };
  const sees = async (post: string) => (await call("GET", `posts/${post}`)).status === 200;
  const notices = async () => (await ok("GET", "notices")).notices as { kind: string; person: { id: string }; post: { id: string } | null; text: string; isRead: boolean }[];
  const upload = async (data: string, kind = "moment") => { const raw = Buffer.from(data), r = await s.call("PUT", `/v1/blobs/${sha(raw)}?kind=${kind}`, { token, raw }); assert.equal(r.status, 200); return sha(raw); };
  return { token, id, code: profile.code as string, name, call, ok, post, feed, wall, sees, notices, upload };
}
async function befriend(a: User, b: User) {
  assert.deepEqual(await a.ok("PUT", `friends/${b.id}`), { relation: "sent" });
  assert.deepEqual(await b.ok("POST", `friends/${a.id}/accept`), { relation: "friend" });
}
const db = <T>(work: (db: DatabaseSync) => T): T => { const d = new DatabaseSync(join(s.dataDir, "gymgang.db")); try { return work(d); } finally { d.close(); } };
// 不能用同步的：服务器在同一个进程里，电脑忙时会卡到连接超时
const moderate = async (...args: string[]) => (await promisify(execFile)(process.execPath, [join(import.meta.dirname, "../src/moderate.ts"), ...args], { env: { ...process.env, DATA_DIR: s.dataDir }, cwd: s.dataDir })).stdout;
const file = (user: User, name: string) => existsSync(join(s.dataDir, "blobs", user.id, name));

test("资料：第一次访问就有，名字和头像要合规", async () => {
  const token = await s.login("profile"), get = () => s.call("GET", "/v1/moments/me", { token }), put = (body: unknown) => s.call("PUT", "/v1/moments/me", { token, body });
  const first = (await get()).body;
  assert.deepEqual([first.profile.name, first.profile.avatar, first.profile.lookBackDays, first.unread, first.friends, first.requests], ["", null, 0, 0, 0, 0]);
  assert.match(first.profile.code, /^[a-z2-9]{10}$/);
  assert.equal((await get()).body.profile.code, first.profile.code, "号码不变");
  assert.equal((await put({ name: "  阿\u202e远\n\u0007 " })).body.profile.name, "阿远");
  for (const name of ["", "   ", "字".repeat(31), 3]) assert.equal((await put({ name })).status, 400);
  assert.equal((await put({ name: "👨‍👩‍👧".repeat(3) })).status, 200, "组合表情要完整留下");
  assert.equal((await put({ name: "网络 赌博" })).body.error.code, "blocked_words");
  assert.equal((await put({ lookBackDays: 7 })).status, 400);
  assert.equal((await put({ avatar: "a".repeat(64) })).body.error.code, "missing_blobs");
  assert.equal((await s.call("GET", "/v1/moments/me")).status, 401);
});


test("发动态：重复发是同一条，编辑保留时间，别人改不了删不掉", async () => {
  const [a, b] = [await person("甲"), await person("乙")], id = randomUUID(), at = Date.now() - 5000;
  const card = { name: "推日", sets: 20, seconds: 3120, volumeKg: 5000.5, lift: "卧推", liftKey: "bench", equipment: "barbell", mode: "weightReps", weightKg: 63.5, reps: 8, isPounds: true };
  const first = await a.ok("PUT", `posts/${id}`, { text: " 第一次 \r\n一边一片\u0000 ", card: { ...card, bodyWeightKg: 70, heartRate: 150, location: "这里" }, scope: "public", at });
  assert.deepEqual(first.card, card, "体重、心率、位置不会留下");
  assert.deepEqual([first.text, first.at, first.publishesAt, first.author.relation], ["第一次 \n一边一片", at, null, "self"]);
  const second = await a.ok("PUT", `posts/${id}`, { text: "改了", scope: "public", at: 1 });
  assert.deepEqual([second.text, second.at, second.card], ["改了", at, null]);
  assert.equal((await a.wall(a) as string[]).length, 1);

  assert.equal((await b.call("PUT", `posts/${id}`, { text: "抢", scope: "public" })).body.error.code, "conflict");
  assert.equal((await b.call("DELETE", `posts/${id}`)).status, 404);
  assert.equal((await b.ok("GET", `posts/${id}`)).text, "改了");
  assert.deepEqual(await a.ok("DELETE", `posts/${id}`), {});
  assert.deepEqual(await a.ok("DELETE", `posts/${id}`), {}, "再删一次也算成功");
  assert.equal(await a.sees(id), false);

  const early = await a.ok("PUT", `posts/${randomUUID()}`, { text: "早", scope: "self", at: 5 }), late = await a.ok("PUT", `posts/${randomUUID()}`, { text: "晚", scope: "self", at: Date.now() + DAY });
  assert.ok(early.at > Date.now() - 31 * DAY && late.at <= Date.now(), "时间限制在 30 天内到现在");
});

test("发动态：不合规的被拒绝", async () => {
  const a = await person("甲"), put = (body: unknown) => a.call("PUT", `posts/${randomUUID()}`, body), photo = { sha: "a".repeat(64), thumb: "b".repeat(64), w: 1, h: 1 };
  for (const body of [{ scope: "public" }, { text: "  ", scope: "public" }, { text: "字".repeat(501), scope: "public" }, { text: "a", scope: "all" }, { text: "a" }, { text: "a", scope: "only", people: ["x"] }, { text: "a", scope: "public", delay: 4000 }]) {
    assert.equal((await put(body)).body.error.code, "bad_request", JSON.stringify(body));
  }
  const b = await person("乙");   // 每分钟最多发 10 条，换个人
  for (const card of [{ sets: -1 }, { sets: 1.5 }, { weightKg: 1e9 }, { reps: "8" }]) assert.equal((await b.call("PUT", `posts/${randomUUID()}`, { card, scope: "public" })).status, 400);
  assert.equal((await b.call("PUT", `posts/${randomUUID()}`, { scope: "public", photos: Array(10).fill(photo) })).body.error.code, "too_many_photos");
});

test("发动态：别人看得到的都过滤屏蔽词，照片要先传", async () => {
  const a = await person("甲"), put = (body: unknown) => a.call("PUT", `posts/${randomUUID()}`, body);
  assert.equal((await put({ text: "色情 网站", scope: "public" })).body.error.code, "blocked_words");
  assert.equal((await put({ card: { name: "porn" }, scope: "public" })).body.error.code, "blocked_words");
  assert.deepEqual((await put({ text: "色情 网站", scope: "friends" })).body.error, { code: "blocked_words", message: "里面有色情内容", kind: "sexual" });
  assert.equal((await put({ text: "色情 网站", scope: "self" })).status, 200, "只有自己看的不管");
  const id = randomUUID(), said = (text: string) => a.call("PUT", `posts/${id}/comments/${randomUUID()}`, { text });
  await a.post({ text: "练到傻逼", scope: "friends" }, id);
  assert.equal((await said("傻逼")).status, 200, "朋友之间开玩笑不管");
  assert.equal((await said("约 炮")).body.error.kind, "sexual");
  assert.equal((await a.call("PUT", `posts/${id}`, { text: "练到傻逼", scope: "public" })).body.error.kind, "abuse", "改成公开时再查");
  assert.equal((await put({ scope: "public", photos: [{ sha: "a".repeat(64), thumb: "b".repeat(64), w: 1, h: 1 }] })).body.error.code, "missing_blobs");
  assert.equal((await put({ card: { name: "推".repeat(100) }, scope: "public" })).body.card.name.length, 80);
});

const set = (weightKg: number, reps: number, more: object = {}) => ({ weightKg, reps, durationSeconds: 0, distanceMeters: 0, isWarmup: false, ...more });
const SUMMARY = { name: "推日", sets: 6, seconds: 3120, volumeKg: 2100, lift: "杠铃卧推", liftKey: "bench_press", equipment: "barbell", mode: "weightReps", weightKg: 80, reps: 5, isPounds: false };
const EXERCISES = [
  { key: "bench_press", name: "杠铃卧推", equipment: "barbell", mode: "weightReps", sets: [set(20, 12, { isWarmup: true }), set(60, 10), set(70, 8), set(80, 5)] },
  { key: "", name: "我的秘密划船", equipment: "other", mode: "bodyweight", sets: [set(5, 8)] },
  { key: "treadmill", name: "跑步机", equipment: "machine", mode: "cardio", sets: [set(0, 0, { durationSeconds: 1200, distanceMeters: 3000.5 })] },
];
const DETAILED = { ...SUMMARY, exercises: EXERCISES };
/** 信息流和个人页里的样子 */
const LISTED = {
  ...SUMMARY, hasExercises: true, moveCount: 3, moves: [
    { key: "bench_press", name: "杠铃卧推", equipment: "barbell", mode: "weightReps", sets: 3, warmupSets: 1, bars: [58, 89, 95, 100] },
    { key: "", name: "我的秘密划船", equipment: "other", mode: "bodyweight", sets: 1, warmupSets: 0, bars: [65] },
    { key: "treadmill", name: "跑步机", equipment: "machine", mode: "cardio", sets: 1, warmupSets: 0, bars: [65] },
  ],
};

test("训练明细：按原样存取，只在打开那一条时给，别的一律不收", async () => {
  const [me, reader] = [await person("我"), await person("读")], id = randomUUID();
  const noisy = { ...SUMMARY, bodyWeightKg: 72, exercises: EXERCISES.map((e) => ({ ...e, note: "左肩有点疼", heartRate: 150, sets: e.sets.map((s) => ({ ...s, rpe: 9, note: "好累", bodyWeightKg: 72, isCompleted: true, completedAt: 1 })) })) };
  assert.deepEqual((await me.ok("PUT", `posts/${id}`, { card: noisy, scope: "public" })).card, DETAILED, "备注、体重、心率、感受不会留下");
  assert.deepEqual((await reader.ok("GET", `posts/${id}`)).card, DETAILED);
  assert.deepEqual(db((d) => JSON.parse((d.prepare("SELECT card FROM posts WHERE id = ?").get(id) as { card: string }).card)), DETAILED, "存下来的也只有这些");
  // 信息流和个人页只多一份动作清单，通知里只说有明细
  await reader.ok("PUT", `posts/${id}/like`);
  const lists = [await reader.ok("GET", "feed?tab=plaza&limit=1"), await me.ok("GET", "feed?tab=friends&limit=1"), await reader.ok("GET", `people/${me.id}/posts`)].map((page) => page.posts[0]);
  for (const post of lists) assert.deepEqual([post.id, post.card], [id, LISTED]);
  const notice = (await me.ok("GET", "notices")).notices[0].post;
  assert.deepEqual([notice.id, notice.card], [id, { ...SUMMARY, hasExercises: true }]);
  // 没写的数算 0
  const short = await me.ok("PUT", `posts/${randomUUID()}`, { card: { name: "a", exercises: [{ key: "", name: "a", equipment: "other", mode: "weightReps", sets: [{}] }] }, scope: "self" });
  assert.deepEqual(short.card.exercises[0].sets, [set(0, 0)]);
});

test("动作清单：动作多时只列前 12 个，组数和总数对得上，不带重量和次数", async () => {
  const [me, reader] = [await person("我"), await person("读")], id = randomUUID();
  // 第 i 个动作：i % 3 组热身，再加 i % 4 组正式的；只做了热身的也列出来
  const exercises = Array.from({ length: 20 }, (_, i) => ({ key: `move_${i}`, name: `动作 ${i}`, equipment: "dumbbell", mode: "weightReps", sets: [...Array<object>(i % 3).fill(set(12.5, 15, { isWarmup: true })), ...Array<object>(i % 3 ? i % 4 : i % 4 + 1).fill(set(37.5, 9))] }));
  await me.ok("PUT", `posts/${id}`, { card: { ...SUMMARY, exercises }, scope: "public" });
  const { card } = (await reader.ok("GET", "feed?tab=plaza&limit=1")).posts[0];
  assert.deepEqual([card.moveCount, card.moves.length, card.exercises], [20, 12, undefined]);
  for (const [i, move] of card.moves.entries()) {
    assert.deepEqual(Object.keys(move).sort(), ["bars", "equipment", "key", "mode", "name", "sets", "warmupSets"]);
    assert.equal(move.bars.length, exercises[i]!.sets.length, "一组一根");
    assert.deepEqual([move.key, move.name, move.warmupSets, move.sets + move.warmupSets], [`move_${i}`, `动作 ${i}`, i % 3, exercises[i]!.sets.length]);
  }
  assert.ok(!JSON.stringify(card.moves).includes("37.5"));
  // 新版 App 用信息流里的卡片改文字，清单会一起带回来：不存，也不当成明细
  assert.equal((await me.ok("PUT", `posts/${id}`, { text: "改了", card, scope: "public" })).card.exercises.length, 20);
  const stored = db((d) => JSON.parse((d.prepare("SELECT card FROM posts WHERE id = ?").get(id) as { card: string }).card));
  assert.deepEqual([stored.moves, stored.moveCount, stored.hasExercises], [undefined, undefined, undefined]);
  // 旧动态没有明细，也就没有清单
  await me.ok("PUT", `posts/${randomUUID()}`, { card: { ...SUMMARY, moves: card.moves, moveCount: 20 }, scope: "public" });
  assert.deepEqual((await reader.ok("GET", "feed?tab=plaza&limit=1")).posts[0].card, SUMMARY);
});

test("超级组：编号跟着明细和动作清单走，只剩一个动作的不算，没带的和以前一样", async () => {
  const [me, reader] = [await person("我"), await person("读")], [e] = EXERCISES as [typeof EXERCISES[0]], id = randomUUID();
  const groups = (list: { superset?: number }[]) => list.map((x) => x.superset);
  const save = async (supersets: unknown[], post = id) => (await me.ok("PUT", `posts/${post}`, { card: { ...SUMMARY, exercises: supersets.map((superset) => ({ ...e, superset })) }, scope: "public" })).card;
  assert.deepEqual(groups((await save([0, 1, 1, 2, 2, 2, undefined])).exercises), [undefined, 1, 1, 2, 2, 2, undefined]);
  assert.deepEqual(groups((await reader.ok("GET", `posts/${id}`)).card.exercises), [undefined, 1, 1, 2, 2, 2, undefined]);
  const listed = (await reader.ok("GET", "feed?tab=plaza&limit=1")).posts[0].card;
  assert.deepEqual(groups(listed.moves), [undefined, 1, 1, 2, 2, 2, undefined]);
  assert.deepEqual([Object.keys(listed.moves[0]).includes("superset"), Object.keys(listed.moves[1]).sort()], [false, ["bars", "equipment", "key", "mode", "name", "sets", "superset", "warmupSets"]], "不是的不带这个字段");
  // 用信息流里的卡片改文字，编号还在
  assert.deepEqual(groups((await me.ok("PUT", `posts/${id}`, { text: "改了", card: listed, scope: "public" })).card.exercises), [undefined, 1, 1, 2, 2, 2, undefined]);
  // 一组被「前 12 个」截断的，清单里剩下的那个还带着编号
  await save([...Array<number>(11).fill(0), 3, 3]);
  assert.equal((await reader.ok("GET", "feed?tab=plaza&limit=1")).posts[0].card.moves[11].superset, 3);
  assert.deepEqual((await save([1, 0, 50, 50])).exercises, [e, e, { ...e, superset: 50 }, { ...e, superset: 50 }]);
  for (const superset of [-1, 51, 1.5, "1", null, true, [1]]) {
    const other = await person("别人");   // 每分钟最多发 10 条，换着人发
    assert.equal((await other.call("PUT", `posts/${randomUUID()}`, { card: { ...SUMMARY, exercises: [{ ...e, superset }, { ...e, superset }] }, scope: "public" })).status, 400, JSON.stringify(superset));
  }
});

test("柱子：高低按整张卡片比，和 App 用同一组例子", () => {
  for (const { name, exercises, bars } of JSON.parse(readFileSync(new URL("bars.json", import.meta.url), "utf8")) as { name: string; exercises: { mode: string; sets: object[] }[]; bars: number[][] }[]) {
    assert.deepEqual(setBars(exercises.map((e) => ({ mode: e.mode, sets: e.sets.map((s) => set(0, 0, s)) }))), bars, name);
  }
  // 不对的数、组数超过上限的，整张都不给
  for (const sets of [[set(NaN, 5)], [set(Infinity, 5)], [set(-5, 5), set(5, 5)], [{ ...set(5, 5), weightKg: "x" as unknown as number }], Array(101).fill(set(60, 8))]) assert.equal(setBars([{ mode: "weightReps", sets: [set(60, 8)] }, { mode: "weightReps", sets }]), null, JSON.stringify(sets).slice(0, 80));
});

test("柱子：只给本来就能打开明细的人；没有明细的没有；明细坏了也不影响整页", async () => {
  const [me, friend, stranger] = [await person("我"), await person("友"), await person("路人")];
  await befriend(me, friend);
  const post = async (card: object, scope: string, people: string[] = []) => { const id = randomUUID(); await me.ok("PUT", `posts/${id}`, { card, scope, people }); return id; };
  const ids = { public: await post(DETAILED, "public"), friends: await post(DETAILED, "friends"), only: await post(DETAILED, "only", [friend.id]), except: await post(DETAILED, "except", [friend.id]), self: await post(DETAILED, "self"), old: await post(SUMMARY, "public") };
  /** 列表里带柱子的那几条 */
  const barred = async (u: User) => {
    const lists = await Promise.all(["feed?tab=plaza", "feed?tab=friends", `people/${me.id}/posts`].map((path) => u.call("GET", path)));
    const found = new Set<string>();
    for (const { id, card, author } of lists.flatMap((page) => page.status === 200 ? page.body.posts : [])) {
      if (author.id !== me.id) continue;   // 广场上还有别的测试发的
      if (!card.moves) { assert.ok(!JSON.stringify(card).includes("bars")); continue; }
      const open = await u.call("GET", `posts/${id}`);
      assert.deepEqual([open.status, open.body.card.exercises.length], [200, card.moves.length], "看得到柱子的，都打得开明细");
      assert.ok(!JSON.stringify(open.body.card).includes("bars"), "明细里已经有重量，不用再带");
      found.add(Object.entries(ids).find(([, x]) => x === id)![0]);
    }
    return [...found].sort();
  };
  assert.deepEqual([await barred(me), await barred(friend), await barred(stranger)], [["except", "friends", "only", "public", "self"], ["friends", "only", "public"], ["public"]]);
  await friend.ok("PUT", `posts/${ids.public}/like`);
  assert.ok(!JSON.stringify(await me.ok("GET", "notices")).includes("bars"), "通知里没有");
  await me.ok("PUT", `people/${stranger.id}/settings`, { blocked: true });
  await me.ok("DELETE", `friends/${friend.id}`);
  assert.deepEqual([await barred(friend), await barred(stranger)], [["public"], []], "删好友、拉黑后跟着变");

  // 自己带来的 bars 不收
  const fake = randomUUID();
  assert.deepEqual((await me.ok("PUT", `posts/${fake}`, { card: { ...DETAILED, bars: [1], exercises: EXERCISES.map((e) => ({ ...e, bars: [1] })) }, scope: "self" })).card, DETAILED);
  await me.ok("DELETE", `posts/${fake}`);

  const broken = [{ exercises: "x" }, { exercises: [null] }, { exercises: [{ ...EXERCISES[0], sets: null }] }, { exercises: [{ ...EXERCISES[0], sets: [null] }] }, { exercises: [{ ...EXERCISES[0], sets: [{ ...set(60, 8), weightKg: "x" }] }, EXERCISES[1]] }];
  for (const change of broken) {
    db((d) => d.prepare("UPDATE posts SET card = ? WHERE id = ?").run(JSON.stringify({ ...SUMMARY, ...change }), ids.friends));
    const { posts } = await me.ok("GET", `people/${me.id}/posts`);
    assert.equal(posts.length, 6, "别的动态照常");
    assert.ok(!JSON.stringify(posts.find((p: { id: string }) => p.id === ids.friends)).includes("bars"), JSON.stringify(change).slice(0, 80));
  }
});

test("训练明细：谁能看和动态本身一样，拉黑、删朋友、改范围后跟着变", async () => {
  const [me, friend, stranger] = [await person("我"), await person("友"), await person("路人")], id = randomUUID();
  await befriend(me, friend);
  const save = (scope: string, people: string[] = []) => me.ok("PUT", `posts/${id}`, { card: DETAILED, scope, people });
  const seen = async () => Promise.all([friend, stranger].map(async (u) => { const r = await u.call("GET", `posts/${id}`); return r.status === 200 ? r.body.card.exercises.length : r.status; }));
  await save("friends");
  assert.deepEqual(await seen(), [3, 404]);
  await save("except", [friend.id]);
  assert.deepEqual(await seen(), [404, 404]);
  await save("public");
  assert.deepEqual(await seen(), [3, 3]);
  await me.ok("PUT", `people/${stranger.id}/settings`, { blocked: true });
  assert.deepEqual(await seen(), [3, 404]);
  await save("friends");
  await me.ok("DELETE", `friends/${friend.id}`);
  assert.deepEqual(await seen(), [404, 404]);
  assert.equal((await me.ok("GET", `posts/${id}`)).card.exercises.length, 3, "自己一直看得到");
});

test("训练明细：不合规的被拒绝，一般的训练都放得下", async () => {
  const [a, b, c] = [await person("甲"), await person("乙"), await person("丙")], [e] = EXERCISES as [typeof EXERCISES[0]], many = <T>(n: number, x: T) => Array<T>(n).fill(x);
  const put = (u: User, exercises: unknown, scope = "public") => u.call("PUT", `posts/${randomUUID()}`, { card: { ...SUMMARY, exercises }, scope });
  const wrong: unknown[] = [
    "x", {}, [null], ["x"], [{ ...e, sets: [] }], [{ ...e, sets: undefined }], [{ ...e, sets: [null] }], [{ ...e, name: "" }], [{ ...e, name: "字".repeat(81) }], [{ ...e, name: 3 }], [{ ...e, key: "../x" }], [{ ...e, equipment: "" }], [{ ...e, mode: "<b>" }],
    [{ ...e, sets: [set(-1, 8)] }], [{ ...e, sets: [set(5001, 8)] }], [{ ...e, sets: [set(60, 1.5)] }], [{ ...e, sets: [set(60, 100_001)] }], [{ ...e, sets: [set(0, 0, { durationSeconds: 86_401 })] }], [{ ...e, sets: [set(0, 0, { distanceMeters: "3" })] }],
    many(51, e), [{ ...e, sets: many(101, set(60, 8)) }], many(6, { ...e, sets: many(100, set(60, 8)) }), many(50, { ...e, name: "字".repeat(80), sets: many(10, set(63.50293180000001, 8, { distanceMeters: 1234.567890123 })) }),
  ];
  // 每分钟最多发 10 条，换着人发
  const people = [a, b, c, await person("丁")];
  for (const [i, exercises] of wrong.entries()) assert.equal((await put(people[i % 3]!, exercises)).status, 400, JSON.stringify(exercises)?.slice(0, 200));
  assert.equal((await put(people[3]!, many(50, { ...e, sets: many(8, set(62.5, 8)) }))).status, 200);
});

test("训练明细：别人看得到的动作名要过屏蔽词，只改范围也要查", async () => {
  const me = await person("我"), id = randomUUID(), card = { ...SUMMARY, exercises: [EXERCISES[0], { ...EXERCISES[1], name: "色情 网站" }] };
  assert.equal((await me.call("PUT", `posts/${id}`, { card, scope: "public" })).body.error.code, "blocked_words");
  await me.ok("PUT", `posts/${id}`, { card, scope: "self" });
  assert.equal((await me.call("PUT", `posts/${id}`, { card: SUMMARY, scope: "public" })).body.error.code, "blocked_words", "没带明细，也会按留着的明细查");
  assert.equal((await me.ok("GET", `posts/${id}`)).scope, "self");
});

test("训练明细：旧动态和旧版 App 照常，编辑时不丢也不补", async () => {
  const [me, reader] = [await person("我"), await person("读")], old = randomUUID(), id = randomUUID();
  assert.deepEqual((await me.ok("PUT", `posts/${old}`, { card: SUMMARY, scope: "public" })).card, SUMMARY);
  assert.deepEqual([(await reader.ok("GET", `posts/${old}`)).card, (await reader.ok("GET", "feed?tab=plaza&limit=1")).posts[0].card], [SUMMARY, SUMMARY], "没有明细的，一个多余的字段都没有");
  // 用信息流里的卡片改文字：旧版 App 只认得摘要，新版会把 hasExercises 带回来
  await me.ok("PUT", `posts/${id}`, { card: DETAILED, scope: "public" });
  for (const card of [SUMMARY, { ...SUMMARY, hasExercises: true }, { ...SUMMARY, exercises: null }]) assert.deepEqual((await me.ok("PUT", `posts/${id}`, { text: "改了", card, scope: "public" })).card, DETAILED);
  assert.deepEqual((await me.ok("PUT", `posts/${old}`, { text: "改了", card: { ...SUMMARY, hasExercises: true }, scope: "public" })).card, SUMMARY);
  assert.equal((await me.ok("PUT", `posts/${id}`, { text: "不要卡片了", scope: "public" })).card, null);
  assert.deepEqual((await me.ok("PUT", `posts/${id}`, { card: SUMMARY, scope: "public" })).card, SUMMARY, "去掉卡片，明细也一起没了");
});

test("谁能看：公开、朋友、部分可见、不给谁看、只有自己", async () => {
  const [me, friend, other, stranger] = [await person("我"), await person("友"), await person("另一个"), await person("路人")];
  await befriend(me, friend); await befriend(other, me);
  const posts = { public: await me.post(), friends: await me.post({ scope: "friends" }), only: await me.post({ scope: "only", people: [friend.id, stranger.id] }), except: await me.post({ scope: "except", people: [friend.id] }), self: await me.post({ scope: "self" }) };
  const expected: [User, string[]][] = [[me, ["public", "friends", "only", "except", "self"]], [friend, ["public", "friends", "only"]], [other, ["public", "friends", "except"]], [stranger, ["public"]]];
  for (const [who, names] of expected) {
    const ids = names.map((n) => posts[n as keyof typeof posts]).reverse();
    for (const [name, id] of Object.entries(posts)) assert.equal(await who.sees(id), names.includes(name), `${who.name} 看 ${name}`);
    assert.deepEqual(await who.wall(me), ids, `${who.name} 看主页`);
    assert.deepEqual((await who.feed("friends")).filter((id) => Object.values(posts).includes(id)), who === stranger ? [] : ids, `${who.name} 的朋友页`);
    assert.deepEqual((await who.feed("plaza")).filter((id) => Object.values(posts).includes(id)), [posts.public], `${who.name} 的广场`);
  }
  const mine = await me.ok("GET", `posts/${posts.only}`), theirs = await friend.ok("GET", `posts/${posts.only}`);
  assert.deepEqual([mine.scope, mine.people], ["only", [friend.id]], "不是朋友的不留");
  assert.deepEqual([theirs.scope, theirs.people, theirs.author.relation], ["friends", [], "friend"], "别人不知道自己被怎么分的组");
  assert.equal((await stranger.call("PUT", `posts/${posts.friends}/like`)).status, 404, "看不到就不能赞");
  assert.equal((await stranger.call("PUT", `posts/${posts.friends}/comments/${randomUUID()}`, { text: "?" })).status, 404);
});

test("延迟发布：到时间前只有自己看得到，再保存一次立即发布", async () => {
  const [me, friend] = [await person("我"), await person("友")];
  await befriend(me, friend);
  const id = await me.post({ delay: 600, mentions: [friend.id] }), pending = await me.ok("GET", `posts/${id}`);
  assert.ok(pending.publishesAt > Date.now() + 590_000);
  assert.deepEqual([(await me.feed("friends")).includes(id), (await me.feed("plaza")).includes(id), await friend.sees(id), (await friend.feed("friends")).includes(id)], [true, false, false, false]);
  assert.equal((await s.call("GET", `/w/${id}`)).body.toString().includes("练完了"), false);
  assert.equal((await friend.notices()).some((n) => n.kind === "mention"), false, "还没发出就不提醒");
  await me.post({ mentions: [friend.id] }, id);
  assert.equal((await me.ok("GET", `posts/${id}`)).publishesAt, null);
  assert.ok(await friend.sees(id));
  assert.equal((await friend.notices()).filter((n) => n.kind === "mention").length, 1);
  await me.post({ delay: 600, mentions: [friend.id] }, id);
  assert.ok(await friend.sees(id), "已经发出的不会又藏起来");
  assert.equal((await friend.notices()).filter((n) => n.kind === "mention").length, 1, "不重复提醒");

  const soon = await me.post({ delay: 1, mentions: [friend.id] });
  assert.equal(await friend.sees(soon), false);
  await wait(1100);
  assert.ok(await friend.sees(soon));
  assert.equal((await friend.notices())[0]!.post!.id, soon);
});

test("不让 TA 看、不看 TA、允许看多久以前", async () => {
  const [me, friend, stranger] = [await person("我"), await person("友"), await person("路人")];
  await befriend(me, friend);
  const now = await me.post(), old = await me.post({ at: Date.now() - 5 * DAY }), secret = await me.post({ scope: "friends", at: Date.now() - 5 * DAY });
  await me.ok("PUT", "me", { lookBackDays: 3 });
  assert.deepEqual(await friend.wall(me), [now]);
  assert.deepEqual([await friend.sees(secret), await friend.sees(old)], [false, true]);
  assert.ok((await stranger.feed("plaza")).includes(old), "广场不受影响");
  assert.equal((await me.wall(me) as string[]).length, 3, "自己都看得到");
  await me.ok("PUT", "me", { lookBackDays: 0 });
  assert.equal((await friend.wall(me) as string[]).length, 3);

  assert.deepEqual(await me.ok("PUT", `people/${friend.id}/settings`, { hidesMine: true }), { hidesMine: true, mutes: false, blocked: false });
  assert.deepEqual([await friend.sees(secret), await friend.sees(now), await friend.wall(me)], [false, true, []]);
  assert.deepEqual([(await friend.feed("friends")).includes(now), (await friend.feed("plaza")).includes(now)], [false, true]);
  assert.equal((await friend.ok("GET", `people/${me.id}`)).settings.hidesMine, false, "对方不知道");
  await me.ok("PUT", `people/${friend.id}/settings`, { hidesMine: false });

  await friend.ok("PUT", `people/${me.id}/settings`, { mutes: true });
  assert.deepEqual([(await friend.feed("friends")).includes(now), (await friend.feed("plaza")).includes(now), (await friend.wall(me) as string[]).length], [false, false, 3]);
  assert.equal((await stranger.ok("PUT", `people/${me.id}/settings`, { mutes: true, hidesMine: true })).hidesMine, false, "只对朋友有意义");
  assert.equal((await me.call("PUT", `people/${me.id}/settings`, { blocked: true })).status, 400);
});

test("非公开动态的赞和评论只有互相是朋友才看得到；公开的都看得到", async () => {
  const [me, a, b, stranger] = [await person("我"), await person("甲"), await person("乙"), await person("路人")];
  await befriend(me, a); await befriend(me, b);
  for (const scope of ["friends", "public"]) {
    const id = await me.post({ scope }), said = randomUUID();
    for (const u of [a, b, ...(scope === "public" ? [stranger] : [])]) await u.ok("PUT", `posts/${id}/like`);
    await a.ok("PUT", `posts/${id}/comments/${said}`, { text: "厉害" });
    await me.ok("PUT", `posts/${id}/comments/${randomUUID()}`, { text: "谢谢", replyTo: said });
    const look = async (u: User) => { const p = await u.ok("GET", `posts/${id}`); return [p.likes.count, p.likes.mine, p.likes.names.map((n: { name: string }) => n.name), p.comments.map((c: { text: string; replyTo: { name: string } | null; canDelete: boolean }) => [c.text, c.replyTo?.name ?? null, c.canDelete]), p.commentCount]; };
    if (scope === "friends") {
      assert.deepEqual(await look(me), [2, false, ["甲", "乙"], [["厉害", null, true], ["谢谢", "甲", true]], 2]);
      assert.deepEqual(await look(b), [1, true, ["乙"], [["谢谢", null, false]], 1], "看不到甲，也看不到甲的名字");
    } else {
      assert.deepEqual(await look(me), [3, false, ["甲", "乙", "路人"], [["厉害", null, true], ["谢谢", "甲", true]], 2]);
      assert.deepEqual((await look(b)).slice(0, 3), [3, true, ["乙", "甲", "路人"]], "自己排最前");
      assert.deepEqual((await look(stranger)).slice(4), [2]);
    }
  }
});

test("赞、评论、回复的通知：重复操作只有一条，取消就撤掉", async () => {
  const [me, a, b] = [await person("我"), await person("甲"), await person("乙")];
  await befriend(me, a); await befriend(me, b); await befriend(a, b);
  const start = (await me.notices()).length, id = await me.post(), said = randomUUID();
  await a.ok("PUT", `posts/${id}/like`);
  assert.deepEqual((await a.ok("PUT", `posts/${id}/like`)).likes, { count: 1, mine: true, names: [{ id: a.id, name: "甲" }] });
  const comment = await a.ok("PUT", `posts/${id}/comments/${said}`, { text: "稳" });
  assert.deepEqual(await a.ok("PUT", `posts/${id}/comments/${said}`, { text: "稳" }), comment, "重复发是同一条");
  assert.equal((await b.call("PUT", `posts/${id}/comments/${said}`, { text: "抢" })).status, 409);
  await b.ok("PUT", `posts/${id}/comments/${randomUUID()}`, { text: "真稳", replyTo: said });
  assert.deepEqual((await me.notices()).slice(0, -start).map((n) => [n.kind, n.person.id, n.text]), [["comment", b.id, "真稳"], ["comment", a.id, "稳"], ["like", a.id, ""]]);
  assert.deepEqual((await a.notices())[0]!.kind, "reply");
  await me.ok("PUT", `posts/${id}/like`);
  assert.equal((await me.notices()).length, start + 3, "不给自己发");

  const { unread } = await me.ok("GET", "feed?tab=plaza");
  assert.equal(unread, start + 3);
  const page = await me.ok("GET", "notices?limit=1");
  assert.ok(page.next);
  assert.equal((await me.ok("GET", `notices?limit=1&before=${page.next}`)).notices[0].text, "稳");
  assert.deepEqual(await me.ok("POST", "notices/read", { upTo: page.notices[0].at - 1 }), { unread: 1 });
  assert.deepEqual((await me.notices()).map((n) => n.isRead).slice(0, 2), [false, true]);

  await a.ok("DELETE", `posts/${id}/like`);
  assert.deepEqual(await b.ok("DELETE", `posts/${id}/comments/${said}`), {});
  assert.equal((await me.ok("GET", `posts/${id}`)).commentCount, 2, "别人的评论删不掉");
  await me.ok("DELETE", `posts/${id}/comments/${said}`);
  assert.deepEqual((await me.notices()).slice(0, -start).map((n) => n.text), ["真稳"], "动态作者可以删，通知一起撤掉");
  assert.equal((await b.call("PUT", `posts/${id}/comments/${randomUUID()}`, { text: "招 嫖" })).body.error.code, "blocked_words");
  for (const text of ["", " ", "字".repeat(301), 1]) assert.equal((await b.call("PUT", `posts/${id}/comments/${randomUUID()}`, { text })).status, 400);
});

test("提醒谁看：只有朋友，名字只给作者和被提醒的人", async () => {
  const [me, a, b, stranger] = [await person("我"), await person("甲"), await person("乙"), await person("路人")];
  await befriend(me, a); await befriend(me, b);
  const id = await me.post({ mentions: [a.id, b.id, stranger.id] }), names = async (u: User) => (await u.ok("GET", `posts/${id}`)).mentions.map((m: { name: string }) => m.name);
  assert.deepEqual([await names(me), await names(a), await names(stranger)], [["甲", "乙"], ["甲"], []]);
  assert.equal((await stranger.notices()).length, 0);
  await me.post({ mentions: [b.id] }, id);
  assert.equal((await a.notices()).some((n) => n.kind === "mention"), false, "不提醒了就撤掉");
  await me.post({ mentions: [b.id], scope: "except", people: [b.id] }, id);
  assert.equal((await b.notices()).some((n) => n.kind === "mention"), false, "看不到的动态不提醒");
});

test("加朋友：申请、撤回、拒绝、同意、互相申请、删除", async () => {
  const [a, b, c] = [await person("甲"), await person("乙"), await person("丙")];
  assert.deepEqual((await a.ok("GET", `codes/${b.code}`)).person, { id: b.id, name: "乙", avatar: null, relation: "none" });
  assert.equal((await a.call("GET", "codes/zzzzzzzzzz")).status, 404);
  assert.deepEqual(await a.ok("PUT", `friends/${b.id}`), { relation: "sent" });
  assert.deepEqual(await a.ok("PUT", `friends/${b.id}`), { relation: "sent" });
  assert.equal((await b.notices()).length, 1);
  assert.equal((await a.call("POST", `friends/${b.id}/accept`)).status, 404, "不能替对方同意");
  assert.deepEqual((await b.ok("GET", "friends")).requests.map((r: { person: { id: string; relation: string } }) => [r.person.id, r.person.relation]), [[a.id, "received"]]);
  assert.deepEqual(await a.ok("DELETE", `friends/${b.id}`), { relation: "none" });
  assert.equal((await b.notices()).length, 0, "撤回后通知也没了");
  await a.ok("PUT", `friends/${b.id}`);
  assert.deepEqual(await b.ok("DELETE", `friends/${a.id}`), { relation: "none" }, "拒绝");
  await befriend(a, b);
  assert.equal((await a.notices())[0]!.kind, "accept");
  await c.ok("PUT", `friends/${a.id}`);
  assert.deepEqual(await a.ok("PUT", `friends/${c.id}`), { relation: "friend" }, "对方已经申请过");
  const list = (await a.ok("GET", "friends")).friends;
  assert.deepEqual(list.map((f: { person: { name: string } }) => f.person.name).sort(), ["丙", "乙"]);
  assert.ok(list[0].since > Date.now() - 60_000);
  assert.deepEqual([(await a.ok("GET", "me")).friends, (await a.ok("GET", `people/${a.id}`)).person.relation], [2, "self"]);
  const secret = await a.post({ scope: "friends" });
  assert.ok(await b.sees(secret));
  await b.ok("DELETE", `friends/${a.id}`);
  assert.deepEqual([await b.sees(secret), (await a.ok("GET", "me")).friends], [false, 1], "删除是双方的");
  assert.equal((await a.call("PUT", `friends/${randomUUID()}`)).status, 404);
});

test("拉黑：互相什么都看不到，朋友关系解除，解除拉黑后要重新加", async () => {
  const [a, b, c] = [await person("甲"), await person("乙"), await person("丙")];
  await befriend(a, b); await befriend(a, c); await befriend(b, c);
  const mine = await a.post(), theirs = await b.post(), shared = await c.post();
  await a.ok("PUT", `posts/${theirs}/like`);
  await b.ok("PUT", `posts/${shared}/like`);
  await b.ok("PUT", `posts/${shared}/comments/${randomUUID()}`, { text: "好" });
  await b.ok("PUT", `posts/${mine}/comments/${randomUUID()}`, { text: "好" });
  assert.equal((await a.ok("PUT", `people/${b.id}/settings`, { blocked: true })).blocked, true);
  assert.deepEqual([await b.sees(mine), await a.sees(theirs), await b.wall(a), await a.wall(b)], [false, false, 404, []]);
  assert.deepEqual([(await b.feed("plaza")).includes(mine), (await a.feed("plaza")).includes(theirs)], [false, false]);
  assert.deepEqual([(await b.call("GET", `people/${a.id}`)).status, (await b.call("GET", `codes/${a.code}`)).status, (await a.call("GET", `codes/${b.code}`)).status, (await b.call("PUT", `friends/${a.id}`)).status, (await a.call("PUT", `friends/${b.id}`)).status], [404, 404, 404, 404, 404]);
  const seen = await a.ok("GET", `posts/${shared}`);
  assert.deepEqual([seen.likes.count, seen.commentCount], [0, 0], "共同朋友下面也看不到");
  assert.deepEqual([(await a.ok("GET", `posts/${mine}`)).commentCount, (await a.notices()).some((n) => n.person.id === b.id), (await b.notices()).some((n) => n.person.id === a.id)], [0, false, false]);
  assert.deepEqual((await a.ok("GET", "friends")).blocked.map((p: { id: string }) => p.id), [b.id]);
  assert.deepEqual((await b.ok("GET", "friends")).friends.map((f: { person: { id: string } }) => f.person.id), [c.id]);
  await a.ok("PUT", `people/${b.id}/settings`, { blocked: false });
  assert.deepEqual([await b.sees(mine), (await b.ok("GET", `people/${a.id}`)).person.relation], [true, "none"]);
});

test("禁止一个人：动态、评论、赞、模板和链接别人都看不到，解除后都回来", async () => {
  const [me, a, b] = [await person("我"), await person("甲"), await person("乙")], said = randomUUID(), routine = randomUUID();
  await befriend(me, a);
  const open = await me.post(), close = await me.post({ scope: "friends" }), other = await a.post();
  await me.ok("PUT", `posts/${other}/comments/${said}`, { text: "一条评论" });
  await me.ok("PUT", `posts/${other}/like`);
  await me.ok("PUT", `routines/${routine}`, { name: "推日", items: [] });
  const look = async () => {
    const post = await b.ok("GET", `posts/${other}`), web = async (path: string) => (await s.call("GET", path)).body.toString() as string;
    return [await b.sees(open), await a.sees(close), (await b.feed("plaza")).includes(open), post.commentCount, post.likes.count, (await a.ok("GET", `people/${me.id}/routines`)).routines.length, (await web(`/w/${open}`)).includes("练完了"), (await web(`/u/${me.code}`)).includes("我"), (await a.notices()).filter((n) => n.post).length];
  };
  const shown = [true, true, true, 1, 1, 1, true, true, 2], before = await look();
  assert.deepEqual(before, shown);
  await moderate("ban", me.id);
  assert.deepEqual(await look(), [false, false, false, 0, 0, 0, false, false, 0]);
  assert.ok(await me.sees(open), "自己还看得到自己的");
  assert.equal((await me.ok("GET", `posts/${other}`)).commentCount, 1);
  await me.ok("DELETE", `posts/${close}`);
  await moderate("unban", me.id);
  assert.deepEqual(await look(), shown.map((x, i) => i === 1 ? false : x));
});

test("看举报的照片：网址一小时内有效，只有那几张，数据库里不存原来的网址", async () => {
  const me = await person("我"), photo = { sha: await me.upload("大图"), thumb: await me.upload("小图"), w: 3, h: 2 }, avatar = await me.upload("头像");
  await me.ok("PUT", "me", { avatar });
  const id = await me.post({ photos: [photo] }), link = async (which: string) => /：(\/review\/\S+)$/m.exec(await moderate("show", which))?.[1] ?? "";
  const path = await link(id), html = await s.call("GET", path);
  assert.match(path, /^\/review\/[\w-]{32}$/);
  assert.equal(html.body.toString().match(/<img /g)?.length, 1);
  assert.match((await fetch(s.base + path)).headers.get("content-security-policy")!, /img-src 'self'/);
  assert.equal((await s.call("GET", `${path}/0`)).body.toString(), "大图");
  assert.equal((await s.call("GET", `${path}/1`)).status, 404);
  assert.equal((await s.call("GET", `${await link(me.id)}/0`)).body.toString(), "头像");
  assert.equal(await link(await me.post()), "", "没有照片就没有网址");
  assert.equal(db((d) => d.prepare("SELECT count(*) AS n FROM meta WHERE key LIKE ? OR value LIKE ?").get(`%${path.slice(8)}%`, `%${path.slice(8)}%`) as { n: number }).n, 0);
  db((d) => d.exec("UPDATE meta SET value = json_set(value, '$.until', 1) WHERE key LIKE 'review:%'"));
  assert.equal((await s.call("GET", path)).body.toString().includes("<img"), false);
  assert.equal((await s.call("GET", `${path}/0`)).status, 404);
  assert.equal((await s.call("GET", `/review/${"a".repeat(32)}/0`)).status, 404);
  await s.app.maintain();
  assert.equal(db((d) => d.prepare("SELECT count(*) AS n FROM meta WHERE key LIKE 'review:%'").get() as { n: number }).n, 0);
  assert.equal(db((d) => d.prepare("SELECT count(*) AS n FROM meta").get() as { n: number }).n, 1, "别的不动");
  await moderate("clear-avatar", me.id);
  assert.equal((await me.ok("GET", "me")).profile.avatar, null);
});

test("举报：3 个不同的人举报后公开动态隐藏，命令行可以处理", async () => {
  const [me, ...others] = [await person("我"), await person("甲"), await person("乙"), await person("丙")], [a, b, c] = others as [User, User, User];
  const id = await me.post({ text: "一条动态" }), report = (u: User, target: unknown = { post: id }) => u.ok("POST", "reports", { reason: "spam", text: "广告", ...target as object });
  for (let i = 0; i < 3; i++) await report(a);
  await report(b);
  assert.ok(await c.sees(id), "同一个人反复举报只算一次");
  await report(c);
  assert.deepEqual([await c.sees(id), (await c.feed("plaza")).includes(id), await me.sees(id), (await s.call("GET", `/w/${id}`)).body.toString().includes("一条动态")], [false, false, true, false]);
  assert.match(await moderate("list"), new RegExp(`不到 1 小时前  spam  3 人举报\n  动态 ${id}（已隐藏），来自 我（用户 ${me.id}）\n  一条动态\n`));
  assert.match(await moderate("show", id), /公开，已隐藏\n一条动态\n(举报：不到 1 小时前 spam：广告\n){3}$/);
  await moderate("restore", id);
  assert.ok(await c.sees(id));
  await report(a);
  assert.ok(await c.sees(id), "恢复后重新计数");
  await moderate("hide", id);
  assert.equal(await c.sees(id), false);

  const said = randomUUID(), other = await a.post();
  await me.ok("PUT", `posts/${other}/comments/${said}`, { text: "骂人的话" });
  await report(b, { comment: said });
  await report(b, { person: me.id });
  assert.match(await moderate(), /骂人的话/);
  await moderate("delete", said);
  assert.equal((await a.ok("GET", `posts/${other}`)).commentCount, 0);
  await moderate("ban", me.id);
  assert.equal((await moderate()).includes(me.id), false);
  assert.match(await moderate("show", me.id), /已禁止.*\n.*公开动态.*\n.*处理过/s);
  assert.equal((await me.call("PUT", `posts/${randomUUID()}`, { text: "a", scope: "public" })).body.error.code, "banned");
  assert.equal((await me.call("PUT", `posts/${other}/comments/${randomUUID()}`, { text: "a" })).body.error.code, "banned");
  assert.equal((await me.call("PUT", "me", { name: "换个名字" })).body.error.code, "banned");
  assert.equal((await me.call("PUT", `friends/${a.id}`)).body.error.code, "banned");
  assert.equal((await me.call("PUT", "me", { lookBackDays: 3 })).status, 200, "收紧谁能看总是可以的");
  await moderate("unban", me.id);
  await me.post();
  await moderate("clear-name", me.id);
  assert.equal((await me.ok("GET", "me")).profile.name, `user-${me.id.slice(0, 4)}`);
  await moderate("delete", id);
  assert.equal(await me.sees(id), false);
  await assert.rejects(moderate("hide", "nope"));
  await assert.rejects(moderate("show", "nope"));
  assert.equal((await a.call("POST", "reports", { reason: "spam", post: id })).status, 404);
  for (const body of [{ reason: "spam" }, { reason: "x", person: me.id }, { reason: "spam", person: me.id, post: other }]) assert.equal((await a.call("POST", "reports", body)).status, 400);
});

test("删掉的动态，晚到的草稿不能再把它发出来；别人的编号不受影响", async () => {
  const [me, other] = [await person("我"), await person("别人")], id = await me.post(), waiting = randomUUID();
  assert.equal((await other.call("DELETE", `posts/${id}`)).status, 404);
  await me.ok("DELETE", `posts/${id}`);
  await me.ok("DELETE", `posts/${id}`);
  await me.ok("DELETE", `posts/${waiting}`);
  for (const gone of [id, waiting]) assert.deepEqual((({ status, body }) => [status, body.error.code])(await me.call("PUT", `posts/${gone}`, { text: "又来了", scope: "public" })), [410, "deleted"]);
  assert.equal(await other.sees(id), false);
  await other.post({}, waiting);
});

test("有别人说过话的非公开动态不能改成公开；没有的可以", async () => {
  const [me, friend, too] = [await person("我"), await person("友"), await person("另一个")];
  await befriend(me, friend);
  const widen = async (id: string, scope = "public", who = me) => { const r = await who.call("PUT", `posts/${id}`, { text: "改了", scope }); return r.status === 200 ? r.body.scope : r.body.error.code; };
  const liked = await me.post({ scope: "friends" }), said = await me.post({ scope: "only", people: [friend.id] }), quiet = await me.post({ scope: "friends" }), open = await too.post(), words = randomUUID();
  await friend.ok("PUT", `posts/${liked}/like`);
  await friend.ok("PUT", `posts/${said}/comments/${words}`, { text: "只跟你说" });
  await me.ok("PUT", `posts/${quiet}/like`);
  await me.ok("PUT", `posts/${quiet}/comments/${randomUUID()}`, { text: "自己说的" });
  await friend.ok("PUT", `posts/${open}/like`);
  assert.deepEqual([await widen(liked), await widen(said), await widen(quiet), await widen(open, "public", too)], ["has_replies", "has_replies", "public", "public"]);
  assert.equal((await me.ok("GET", `posts/${liked}`)).text, "练完了", "没改成的一个字也不动");
  assert.equal(await widen(said, "friends"), "friends", "在朋友之间改不受影响");
  // 对方删了评论，我的回复里还带着 TA 的名字
  await me.ok("PUT", `posts/${said}/comments/${randomUUID()}`, { text: "好", replyTo: words });
  await friend.ok("DELETE", `posts/${said}/comments/${words}`);
  assert.equal(await widen(said), "has_replies");
  assert.equal(await widen(open, "friends", too), "friends");
  assert.equal(await widen(open, "public", too), "has_replies", "改窄之后也不能带着旧评论再放开");
});

test("举报过的动态和评论自己不再看到，别人照常", async () => {
  const [me, a, b] = [await person("我"), await person("甲"), await person("乙")], id = await me.post(), other = await me.post(), said = randomUUID();
  await b.ok("PUT", `posts/${other}/comments/${said}`, { text: "难听的话" });
  await a.ok("PUT", `posts/${other}/like`);
  await a.ok("POST", "reports", { reason: "spam", post: id });
  await a.ok("POST", "reports", { reason: "abuse", comment: said });
  await me.ok("POST", "reports", { reason: "abuse", comment: said });
  assert.deepEqual([(await a.feed("plaza")).includes(id), await a.wall(me), (await b.feed("plaza")).includes(id), (await me.feed("friends")).includes(id)], [false, [other], true, true]);
  const count = async (u: User) => { const p = await u.ok("GET", `posts/${other}`); return [p.comments.length, p.commentCount]; };
  assert.deepEqual([await count(a), await count(b)], [[0, 0], [1, 1]]);
  assert.deepEqual((await me.notices()).map((n) => n.kind), ["like"], "通知里也不再出现");
});

test("照片和头像：看得到动态才拿得到，删掉一天后清理，和训练共用的不误删", async () => {
  const [me, friend, stranger] = [await person("我"), await person("友"), await person("路人")];
  await befriend(me, friend);
  const [big, small, both, loose, face] = [await me.upload("大图"), await me.upload("小图"), await me.upload("共用", "exercise"), await me.upload("没用上"), await me.upload("头像")];
  assert.equal((await s.push(me.token, { kind: "exercise", id: "e1", body: "{}", blobs: [both] })).body.results[0].status, "ok");
  const photos = [{ sha: big, thumb: small, w: 1200, h: 900 }, { sha: both, thumb: small, w: 3, h: 4 }], id = await me.post({ scope: "friends", text: "", photos });
  assert.deepEqual((await friend.ok("GET", `posts/${id}`)).photos, photos);
  const get = (u: User, name: string) => u.call("GET", `photos/${id}/${name}`);
  assert.equal((await get(friend, big)).body.toString(), "大图");
  assert.equal((await get(friend, small)).body.toString(), "小图");
  assert.deepEqual([(await get(stranger, big)).status, (await get(friend, loose)).status, (await friend.call("GET", `avatars/${me.id}/${face}`)).status], [404, 404, 404]);
  assert.equal((await s.call("GET", `/v1/blobs/${big}`, { token: friend.token })).status, 404, "同步接口只给自己");
  await me.ok("PUT", "me", { avatar: face });
  const res = await fetch(`${s.base}/v1/moments/avatars/${me.id}/${face}`, { headers: { authorization: `Bearer ${stranger.token}` } });
  assert.deepEqual([res.status, res.headers.get("content-type"), res.headers.get("x-content-type-options"), await res.text()], [200, "image/jpeg", "nosniff", "头像"]);

  await s.push(me.token, { kind: "exercise", id: "e1", base: 1, body: null });
  assert.ok(file(me, both), "动态还在用");
  await s.app.sync.sweep(Date.now() + 2 * DAY);
  assert.deepEqual([big, small, both, loose, face].map((name) => file(me, name)), [true, true, true, false, true]);

  db((d) => d.prepare("UPDATE blobs SET created_at = 1 WHERE user_id = ?").run(me.id));
  await me.post({ scope: "friends", photos: photos.slice(1) }, id);
  await s.app.sync.sweep();
  assert.ok(file(me, big), "刚换下来的留一天");
  await s.app.sync.sweep(Date.now() + 2 * DAY);
  assert.deepEqual([file(me, big), file(me, both)], [false, true]);
  await me.ok("DELETE", `posts/${id}`);
  await me.ok("PUT", "me", { avatar: null });
  await s.app.sync.sweep(Date.now() + 2 * DAY);
  assert.deepEqual([small, both, face].map((name) => file(me, name)), [false, false, false]);
  assert.equal((await s.call("GET", "/v1/me", { token: me.token })).body.bytes, 200, "空间都还回来了，只剩一条删除标记");
});

test("关闭进度照片时，发到动态里的那张留下", async () => {
  const me = await person("我"), optional = (...kinds: string[]) => s.call("PUT", "/v1/me/optional", { token: me.token, body: { kinds } });
  await optional("photo");
  const [shared, secret, later] = [await me.upload("对比图", "photo"), await me.upload("没发的", "photo"), await me.upload("先当动态传", "moment")];
  await me.upload("先当动态传", "photo");
  await s.push(me.token, { kind: "photo", id: "p1", body: "{}", blobs: [shared] }, { kind: "photo", id: "p2", body: "{}", blobs: [secret] });
  const id = await me.post({ photos: [{ sha: shared, thumb: shared, w: 1, h: 1 }] });
  await optional();
  assert.deepEqual([shared, secret, later].map((name) => file(me, name)), [true, false, false]);
  assert.equal((await me.call("GET", `photos/${id}/${shared}`)).status, 200);
});

test("翻页不重不漏，时间相同也一样", async () => {
  const [me, reader] = [await person("我"), await person("读")], at = Date.now() - 1000, ids: string[] = [];
  // 每分钟最多 10 条
  for (let i = 0; i < 9; i++) ids.unshift(await me.post({ at: at + (i > 4 ? 1 : 0) }));
  const seen: string[] = [];
  for (let before = ""; ;) {
    const page = await reader.ok("GET", `people/${me.id}/posts?limit=2${before}`);
    seen.push(...page.posts.map((p: { id: string }) => p.id));
    if (!page.next) break;
    before = `&before=${page.next}`;
  }
  assert.equal(seen.length, 9);
  assert.deepEqual([...seen].sort(), [...ids].sort());
  for (const query of ["limit=0", "limit=51", "before=abc", "limit="]) assert.equal((await reader.call("GET", `feed?${query}`)).status, 400);
  assert.equal((await reader.call("GET", "feed?tab=all")).status, 400);
  await me.post();
  assert.equal((await me.call("PUT", `posts/${randomUUID()}`, { text: "太多了", scope: "public" })).status, 429);
  await reader.post();
});

test("点赞的人很多时只列 20 个，朋友排前面；评论只带最近 50 条", async () => {
  const [me, friend] = [await person("我"), await person("友")], id = await me.post();
  await befriend(me, friend);
  await friend.ok("PUT", `posts/${id}/like`);
  db((d) => {
    d.exec("BEGIN");
    for (let i = 0; i < 60; i++) {
      const user = randomUUID();
      d.prepare("INSERT INTO users (id, created_at) VALUES (?, 1)").run(user);
      d.prepare("INSERT INTO profiles (user_id, name, code) VALUES (?, ?, ?)").run(user, `人${i}`, user);
      d.prepare("INSERT INTO likes VALUES (?, ?, ?)").run(id, user, i);
      d.prepare("INSERT INTO comments (id, post_id, user_id, text, at) VALUES (?, ?, ?, ?, ?)").run(randomUUID(), id, user, String(i), i);
    }
    d.exec("COMMIT");
  });
  const { likes, comments, commentCount } = await me.ok("GET", `posts/${id}`);
  assert.deepEqual([likes.count, likes.names.length, likes.names[0].name], [61, 20, "友"]);
  assert.deepEqual([commentCount, comments.length, comments[0].text, comments.at(-1).text], [60, 50, "10", "59"]);
});

test("网页：只显示公开的，内容都转义，其他情况看不出区别", async () => {
  const me = await person("<b>\"我'");
  const id = await me.post({ text: "<script>alert(1)</script>\n第二行", card: { name: "推日<i>", sets: 20, seconds: 3720, volumeKg: 1000, lift: "卧推", weightKg: 63.502932, reps: 8, isPounds: true } });
  const get = async (path: string, language = "zh-CN") => { const r = await fetch(s.base + path, { headers: { "accept-language": language } }); return { status: r.status, policy: r.headers.get("content-security-policy"), html: await r.text() }; };
  const page = await get(`/w/${id}`), intro = await get("/");
  assert.doesNotMatch(page.html, /<script|<i>|<b>"/);
  assert.match(page.html, /&#60;script&#62;alert\(1\)&#60;\/script&#62;\n第二行/);
  assert.match(page.html, /20 组 · 1 小时 2 分钟 · 2,205 lb<br>卧推 140 lb × 8/);
  assert.match((await get(`/w/${id}`, "en")).html, /20 sets · 1 h 2 min · 2,205 lb/);
  // 明细只给登录的人看
  await me.post({ text: "", card: SUMMARY }, id);
  const before = await get(`/w/${id}`);
  await me.post({ text: "", card: DETAILED }, id);
  assert.deepEqual(await get(`/w/${id}`), before);
  assert.doesNotMatch(before.html, /秘密划船|跑步机/);
  await me.post({ text: "<script>alert(1)</script>" }, id);
  assert.match(page.html, new RegExp(`href="gymgang://post/${id}"`));
  assert.match(page.policy!, /default-src 'none'/);
  for (const hidden of [await me.post({ scope: "friends" }), await me.post({ delay: 60 }), randomUUID()]) assert.deepEqual(await get(`/w/${hidden}`), intro);
  const invite = await get(`/u/${me.code}`);
  assert.match(invite.html, new RegExp(`href="gymgang://friend/${me.code}"`));
  assert.match(invite.html, /&#60;b&#62;&#34;我&#39; 邀请你一起训练/);
  assert.deepEqual(await get("/u/zzzzzzzzzz"), intro);
  assert.match((await get("/", "en")).html, /<html lang="en">/);
  assert.equal((await get("/w/nope")).status, 404);
});

test("注销后，动态、赞、评论、朋友、通知、图片都没了", async () => {
  const [me, friend] = [await person("我"), await person("友")];
  await befriend(me, friend);
  const pic = await me.upload("图"), mine = await me.post({ photos: [{ sha: pic, thumb: pic, w: 1, h: 1 }] }), theirs = await friend.post({ mentions: [me.id] }), said = randomUUID();
  await me.ok("PUT", `posts/${theirs}/like`);
  await friend.ok("PUT", `posts/${theirs}/comments/${said}`, { text: "一" });
  await me.ok("PUT", `posts/${theirs}/comments/${randomUUID()}`, { text: "二", replyTo: said });
  await friend.ok("PUT", `posts/${mine}/like`);
  await friend.ok("POST", "reports", { reason: "other", person: me.id });
  assert.equal((await s.call("DELETE", "/v1/me", { token: me.token })).status, 200);
  const left = await friend.ok("GET", `posts/${theirs}`);
  assert.deepEqual([left.likes.count, left.commentCount, left.mentions], [0, 1, []]);
  assert.deepEqual([await friend.sees(mine), (await friend.ok("GET", "friends")).friends, await friend.notices(), file(me, pic)], [false, [], [], false]);
  db((d) => {
    for (const table of ["profiles", "friends", "friend_requests", "mutes", "blocks", "posts", "deleted_posts", "post_photos", "likes", "comments", "notices"]) assert.equal((d.prepare(`SELECT count(*) AS n FROM ${table} WHERE user_id = ?`.replace("friend_requests WHERE user_id", "friend_requests WHERE from_id")).get(me.id) as { n: number }).n, 0, table);
    assert.equal((d.prepare("SELECT count(*) AS n FROM reports WHERE person_id = ?").get(me.id) as { n: number }).n, 0);
  });
});

test("旧版本的数据库直接升级，原来的内容都在", async () => {
  const p = await startApp(), token = await p.login("old");
  await p.push(token, { id: "a", body: "{}" });
  await p.app.close();
  const path = join(p.dataDir, "gymgang.db"), old = new DatabaseSync(path);
  // 和 README 里退回旧版的步骤一样
  for (const table of ["favorite_routines", "hidden_routines", "shared_routines", "reports", "notices", "comments", "likes", "post_photos", "deleted_posts", "posts", "blocks", "mutes", "friend_requests", "friends", "profiles"]) old.exec(`DROP TABLE ${table}`);
  old.exec("PRAGMA user_version = 2");
  old.close();
  const upgraded = openDB(p.dataDir);
  assert.equal((upgraded.prepare("SELECT count(*) AS n FROM records").get() as { n: number }).n, 1);
  assert.equal((upgraded.prepare("SELECT count(*) AS n FROM posts").get() as { n: number }).n, 0);
  assert.deepEqual(upgraded.prepare("PRAGMA foreign_key_check").all(), []);
  upgraded.close();
  rmSync(p.dataDir, { recursive: true });
});
