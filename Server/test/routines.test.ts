import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { readFileSync, rmSync } from "node:fs";
import { join } from "node:path";
import { DatabaseSync } from "node:sqlite";
import { after, before, test } from "node:test";
import { openDB } from "../src/db.ts";
import { startApp } from "./helpers.ts";

let s: Awaited<ReturnType<typeof startApp>>;
before(async () => { s = await startApp(); });
after(() => s.close());

type User = Awaited<ReturnType<typeof person>>;
type Shared = { id: string; owner: { id: string; name: string; relation: string }; at: number; name: string; items: Record<string, unknown>[] };
const bench = { key: "bench_press", name: "杠铃卧推", muscle: "chest", subMuscle: "midLowerChest", secondary: ["triceps", "shoulders"], equipment: "barbell", mode: "weightReps", sets: 4, warmupSets: 1, reps: 8, weightsKg: [60, 60, 62.5, 0], durationSeconds: 0, distanceMeters: 0, restSeconds: 180, superset: 0 };
const own = { ...bench, key: "", name: "阿棠的独门推胸", subMuscle: "", secondary: [], equipment: "cable", weightsKg: [], superset: 1 };

/** 一个登录好、起了名字的人 */
async function person(name: string) {
  const token = await s.login(`${name}-${randomUUID()}`.slice(0, 40));
  const call = async (method: string, path: string, body?: unknown) => s.call(method, `/v1/moments/${path}`, { token, ...(body === undefined ? {} : { body }) });
  const ok = async (method: string, path: string, body?: unknown) => { const r = await call(method, path, body); assert.equal(r.status, 200, `${method} ${path} ${JSON.stringify(r.body)}`); return r.body; };
  const id = (await ok("PUT", "me", { name })).profile.id as string;
  /** 单个开关 */
  const turn = async (routine: string, on: boolean) => assert.deepEqual(await ok("PUT", `routines/${routine}`, { on }), {});
  const share = async (body: Record<string, unknown> = {}, routine: string = randomUUID()) => { await ok("PUT", `routines/${routine}`, { name: "推日", items: [bench], ...body }); return routine; };
  /** 「训练」和「朋友」页里的「朋友的模板」 */
  const library = async () => ((await ok("GET", "routines")).routines as Shared[]).map((r) => r.id);
  /** 对方主页上的 */
  const wall = async (of: { id: string }) => { const r = await call("GET", `people/${of.id}/routines`); return r.status === 200 ? (r.body.routines as Shared[]).map((x) => x.id) : r.status; };
  const open = async (of: { id: string }, routine: string) => (await call("GET", `people/${of.id}/routines/${routine}`)).status;
  /** 三个入口各看到什么 */
  const sees = async (of: { id: string }, routine: string) => [(await library()).includes(routine), ((w) => Array.isArray(w) ? w.includes(routine) : w)(await wall(of)), await open(of, routine)];
  return { token, id, name, call, ok, share, turn, library, wall, open, sees };
}
async function befriend(a: User, b: User) {
  await a.ok("PUT", `friends/${b.id}`);
  assert.deepEqual(await b.ok("POST", `friends/${a.id}/accept`), { relation: "friend" });
}
const code = (r: { status: number; body: any }) => [r.status, r.body.error?.code];
const EVERYWHERE = [true, true, 200], NOWHERE = [false, false, 404];

test("每组不一样时，朋友看到的、收藏的都是每组的数；没有的还是原来的样子", async () => {
  const [me, friend] = [await person("阿棠"), await person("友")];
  await befriend(me, friend);
  const each = [[10, 0], [10, 60], [8, 70], [5, 80], [5, 82.5]].map(([reps, weightKg]) => ({ reps, weightKg, durationSeconds: 0, distanceMeters: 0 }));
  const pyramid = { ...bench, reps: 10, weightsKg: [60, 70, 80, 82.5], each }, id = await me.share({ items: [{ ...pyramid, each: each.map((e) => ({ ...e, note: "不收" })) }, own] });
  await friend.ok("PUT", `people/${me.id}/routines/${id}/favorite`);
  for (const [who, path] of [[me, "routines/mine"], [friend, "routines"], [friend, `people/${me.id}/routines`], [friend, "routines/favorites"]] as const) assert.deepEqual(((await who.ok("GET", path)).routines as Shared[])[0]!.items, [pyramid, own], path);
  assert.deepEqual((await friend.ok("GET", `people/${me.id}/routines/${id}`) as Shared).items, [pyramid, own]);
  await me.share({ items: [bench] }, id);
  assert.deepEqual((await friend.ok("GET", `people/${me.id}/routines/${id}`) as Shared).items, [bench], "又改成一样，就没有这一项了");
});

test("分享、更新、关掉：自己和朋友看到的一样，再关一次也算成功", async () => {
  const [me, friend] = [await person("阿棠"), await person("友")];
  await befriend(me, friend);
  const id = await me.share({ items: [bench, own] }), seen: Shared = await friend.ok("GET", `people/${me.id}/routines/${id}`);
  assert.deepEqual([seen.id, seen.name, seen.owner.id, seen.owner.name, seen.owner.relation, seen.items], [id, "推日", me.id, "阿棠", "friend", [bench, own]]);
  assert.ok(Math.abs(seen.at - Date.now()) < 60_000);
  assert.deepEqual(await friend.sees(me, id), EVERYWHERE);
  assert.deepEqual([await me.library(), await me.wall(me), await me.open(me, id)], [[], [id], 200], "自己的不算朋友的模板");

  await me.share({ name: "推日 2" }, id);
  const changed: Shared = await friend.ok("GET", `people/${me.id}/routines/${id}`);
  assert.deepEqual([changed.name, changed.items.length, changed.at], ["推日 2", 1, seen.at], "改了内容，先后不变");
  assert.equal((await me.wall(me) as string[]).length, 1);

  assert.deepEqual(await me.ok("DELETE", `routines/${id}`), {});
  assert.deepEqual(await me.ok("DELETE", `routines/${id}`), {});
  assert.deepEqual(await friend.sees(me, id), NOWHERE);
  const mine = await me.ok("GET", "routines/mine");
  assert.deepEqual([mine.on, mine.hidden, mine.routines], [true, [], []], "删掉不算关掉");
  await me.share({}, id);
  assert.deepEqual(await friend.sees(me, id), EVERYWHERE, "从备份里恢复回来，还给好友看");
});

test("单个关掉：别的设备再传也不会打开，自己点开才行", async () => {
  const [me, friend] = [await person("我"), await person("友")];
  await befriend(me, friend);
  const id = await me.share(), other = await me.share(), body = { name: "改了", items: [bench] };
  await me.turn(id, false); await me.turn(id, false);
  assert.deepEqual(code(await me.call("PUT", `routines/${id}`, body)), [410, "not_shared"]);
  assert.deepEqual([await friend.sees(me, id), await friend.sees(me, other)], [NOWHERE, EVERYWHERE], "只关这一个");
  await me.turn(id, true);
  assert.deepEqual(await friend.sees(me, id), NOWHERE, "等 App 再传内容");
  await me.share({}, id);
  assert.deepEqual(await friend.sees(me, id), EVERYWHERE);
  const mine = await me.ok("GET", "routines/mine");
  assert.deepEqual([mine.on, mine.hidden, mine.routines.map((r: Shared) => r.id).sort()], [true, [], [id, other].sort()]);
  // 还没传过的也能先关掉
  const fresh = randomUUID();
  await me.turn(fresh, false);
  assert.deepEqual(code(await me.call("PUT", `routines/${fresh}`, body)), [410, "not_shared"]);
  await me.ok("DELETE", `routines/${fresh}`);
  assert.deepEqual((await me.ok("GET", "routines/mine")).hidden, [fresh], "关掉的删了又恢复，还是关着");
  assert.deepEqual(code(await me.call("PUT", `routines/${id}`, { on: "yes" })), [400, "bad_request"]);
});

test("总开关：关掉后全部看不到，谁传都不收；再打开时单个关掉的还是关着", async () => {
  const [me, friend, other] = [await person("我"), await person("友"), await person("别人")];
  await befriend(me, friend); await befriend(other, friend);
  const [a, b, theirs] = [await me.share(), await me.share(), await other.share()];
  await me.turn(b, false);
  assert.deepEqual(await me.ok("PUT", "routines/mine", { on: false }), { on: false, hidden: [b], routines: [] });
  assert.deepEqual([await friend.sees(me, a), await friend.sees(other, theirs)], [NOWHERE, EVERYWHERE], "只管自己的");
  await me.turn(a, true);
  assert.deepEqual(code(await me.call("PUT", `routines/${a}`, { name: "推日", items: [bench] })), [410, "not_shared"], "全部关掉时，单个打开也没用");
  const db = new DatabaseSync(join(s.dataDir, "gymgang.db"));
  assert.equal((db.prepare("SELECT count(*) AS n FROM shared_routines WHERE user_id = ?").get(me.id) as { n: number }).n, 0, "服务器上也不留");
  db.close();
  assert.equal((await me.ok("PUT", "routines/mine", { on: true })).on, true);
  await me.share({}, a);
  assert.deepEqual(code(await me.call("PUT", `routines/${b}`, { name: "推日", items: [bench] })), [410, "not_shared"]);
  assert.deepEqual([await friend.sees(me, a), await friend.sees(me, b)], [EVERYWHERE, NOWHERE]);
  for (const body of [{}, { on: 1 }, { on: "false" }]) assert.deepEqual(code(await me.call("PUT", "routines/mine", body)), [400, "bad_request"]);
  for (const method of ["GET", "PUT"]) assert.equal((await s.call(method, "/v1/moments/routines/mine", method === "PUT" ? { body: { on: false } } : {})).status, 401);
});

test("收藏：跟着对方变；关掉、删好友、拉黑、不让看以后就没了，恢复了也要重新收藏", async () => {
  const [me, friend] = [await person("我"), await person("友")];
  await befriend(me, friend);
  const [a, b] = [await friend.share({ name: "甲" }), await friend.share({ name: "乙" })];
  const star = (id: string, of = friend, who = me) => who.call("PUT", `people/${of.id}/routines/${id}/favorite`);
  const names = async (who = me) => ((await who.ok("GET", "routines/favorites")).routines as Shared[]).map((r) => r.name);
  assert.deepEqual(await names(), []);
  assert.deepEqual([(await star(a)).body.name, (await star(b)).status, (await star(a)).status], ["甲", 200, 200]);
  assert.deepEqual((await names()).sort(), ["乙", "甲"]);
  assert.deepEqual(await names(friend), [], "对方不知道，也不影响对方");
  await friend.share({ name: "甲改了" }, a);
  assert.deepEqual((await names()).sort(), ["乙", "甲改了"]);
  await me.ok("PUT", `people/${friend.id}/settings`, { mutes: true });
  assert.equal((await names()).length, 2, "不看 TA 的朋友圈，收藏过的还在");

  await friend.turn(a, false);
  assert.deepEqual(await names(), ["乙"]);
  await friend.turn(a, true); await friend.share({ name: "甲" }, a);
  assert.deepEqual(await names(), ["乙"], "重新打开也不会自己回来");
  const gone = [
    [() => friend.ok("PUT", `people/${me.id}/settings`, { hidesMine: true }), () => friend.ok("PUT", `people/${me.id}/settings`, { hidesMine: false })],
    [() => friend.ok("DELETE", `friends/${me.id}`), () => befriend(friend, me)],
    [() => friend.ok("PUT", `people/${me.id}/settings`, { blocked: true }), async () => { await friend.ok("PUT", `people/${me.id}/settings`, { blocked: false }); await befriend(friend, me); }],
    [() => friend.ok("PUT", "routines/mine", { on: false }), async () => { await friend.ok("PUT", "routines/mine", { on: true }); await friend.share({ name: "乙" }, b); }],
  ];
  for (const [lose, restore] of gone) {
    await star(b);
    assert.deepEqual(await names(), ["乙"]);
    await lose!();
    assert.deepEqual([await names(), (await star(b)).status], [[], 404], String(lose));
    await restore!();
    assert.deepEqual(await names(), [], String(lose));
  }
  await star(b);
  await me.ok("DELETE", `people/${friend.id}/routines/${b}/favorite`);
  await me.ok("DELETE", `people/${friend.id}/routines/${b}/favorite`);
  assert.deepEqual([await names(), await friend.sees(friend, b)], [[], [false, true, 200]], "取消收藏不动对方的");
});

test("收藏也要有权限：陌生人的、自己的、没有的都收不了；数量有上限", async () => {
  const [me, friend, stranger] = [await person("我"), await person("友"), await person("路人")];
  await befriend(me, friend);
  const [mine, theirs, hidden] = [await me.share(), await friend.share(), await stranger.share()];
  const star = (owner: { id: string }, id: string) => me.call("PUT", `people/${owner.id}/routines/${id}/favorite`);
  assert.deepEqual([(await star(stranger, hidden)).status, (await star(me, mine)).status, (await star(friend, randomUUID())).status, (await s.call("GET", "/v1/moments/routines/favorites")).status], [404, 404, 404, 401]);
  const db = new DatabaseSync(join(s.dataDir, "gymgang.db"));
  for (let i = 0; i < 200; i++) {
    const id = randomUUID();
    db.prepare("INSERT INTO shared_routines (user_id, id, at, body) VALUES (?, ?, ?, ?)").run(friend.id, id, 5000 + i, JSON.stringify({ name: "多", items: [] }));
    db.prepare("INSERT INTO favorite_routines (user_id, owner_id, id, at) VALUES (?, ?, ?, ?)").run(me.id, friend.id, id, i);
  }
  db.close();
  assert.deepEqual(code(await star(friend, theirs)), [409, "too_many_favorites"]);
});

test("只有好友能看：陌生人、只申请过的、没登录的都看不到，网页和动态里也没有", async () => {
  const [me, friend, stranger, asked] = [await person("我"), await person("友"), await person("路人"), await person("申请过")];
  await befriend(me, friend); await asked.ok("PUT", `friends/${me.id}`);
  const id = await me.share({ name: "秘密推日" });
  assert.deepEqual([await friend.sees(me, id), await stranger.sees(me, id), await asked.sees(me, id)], [EVERYWHERE, NOWHERE, NOWHERE]);
  for (const path of ["routines", `people/${me.id}/routines`, `people/${me.id}/routines/${id}`]) assert.deepEqual(code(await s.call("GET", `/v1/moments/${path}`)), [401, "signed_out"], path);
  for (const path of [`/w/${id}`, `/r/${id}`, `/u/${(await me.ok("GET", "me")).profile.code}`]) assert.equal((await s.call("GET", path)).body.toString().includes("秘密推日"), false, path);
  for (const tab of ["plaza", "friends"]) assert.equal(JSON.stringify(await friend.ok("GET", `feed?tab=${tab}&limit=50`)).includes("秘密推日"), false, tab);
  assert.equal((await stranger.call("GET", `people/${randomUUID()}/routines`)).status, 404);
});

test("删好友：马上看不到，双方都一样；重新加回来又能看", async () => {
  const [me, friend] = [await person("我"), await person("友")];
  await befriend(me, friend);
  const [mine, theirs] = [await me.share(), await friend.share()];
  assert.deepEqual([await friend.sees(me, mine), await me.sees(friend, theirs)], [EVERYWHERE, EVERYWHERE]);
  await friend.ok("DELETE", `friends/${me.id}`);
  assert.deepEqual([await friend.sees(me, mine), await me.sees(friend, theirs)], [NOWHERE, NOWHERE]);
  await befriend(friend, me);
  assert.deepEqual(await friend.sees(me, mine), EVERYWHERE);
});

test("拉黑：互相马上看不到，解除拉黑也不会自动恢复", async () => {
  const [me, other] = [await person("我"), await person("乙")];
  await befriend(me, other);
  const [mine, theirs] = [await me.share(), await other.share()];
  await me.ok("PUT", `people/${other.id}/settings`, { blocked: true });
  assert.deepEqual([await other.sees(me, mine), await me.sees(other, theirs)], [[false, 404, 404], NOWHERE], "被拉黑的连主页都打不开");
  // 就算朋友关系因为别的原因还在，拉黑也要管用
  const db = new DatabaseSync(join(s.dataDir, "gymgang.db"));
  db.prepare("INSERT INTO friends (user_id, friend_id, since) VALUES (?, ?, 1), (?, ?, 1)").run(me.id, other.id, other.id, me.id);
  assert.deepEqual([await other.sees(me, mine), await me.sees(other, theirs)], [[false, 404, 404], NOWHERE]);
  db.prepare("DELETE FROM friends WHERE user_id IN (?, ?)").run(me.id, other.id);
  db.close();
  await me.ok("PUT", `people/${other.id}/settings`, { blocked: false });
  assert.deepEqual(await other.sees(me, mine), NOWHERE);
});

test("「不让 TA 看」也管模板；「不看 TA」只是不出现在训练库里", async () => {
  const [me, friend] = [await person("我"), await person("友")];
  await befriend(me, friend);
  const id = await me.share();
  await me.ok("PUT", `people/${friend.id}/settings`, { hidesMine: true });
  assert.deepEqual(await friend.sees(me, id), NOWHERE);
  await me.ok("PUT", `people/${friend.id}/settings`, { hidesMine: false });
  await friend.ok("PUT", `people/${me.id}/settings`, { mutes: true });
  assert.deepEqual(await friend.sees(me, id), [false, true, 200]);
});

test("冒充别人写：用同一个编号只会存成自己的，别人的改不了删不掉", async () => {
  const [me, thief, friend] = [await person("我"), await person("冒充"), await person("友")];
  await befriend(me, friend); await befriend(me, thief);
  const id = await me.share();
  await thief.share({ name: "假的", owner: { id: me.id }, user_id: me.id, at: 1 }, id);
  await thief.ok("DELETE", `routines/${id}`); await thief.turn(id, false); await thief.ok("PUT", "routines/mine", { on: false });
  const seen: Shared = await friend.ok("GET", `people/${me.id}/routines/${id}`);
  assert.deepEqual([seen.name, seen.owner.id], ["推日", me.id]);
  assert.deepEqual([await friend.library(), await thief.wall(thief)], [[id], []]);
  for (const method of ["PUT", "DELETE", "POST"]) assert.equal((await thief.call(method, `people/${me.id}/routines/${id}`, { name: "假的", items: [bench] })).status, 405, "没有写别人的接口");
  assert.deepEqual([(await s.call("PUT", `/v1/moments/routines/${id}`, { body: { name: "假的", items: [] } })).status, (await s.call("DELETE", `/v1/moments/routines/${id}`)).status], [401, 401]);
});

test("重量按组存下来；备注、文件夹、图片和体重就算传上来也不留", async () => {
  const [me, friend] = [await person("我"), await person("友")];
  await befriend(me, friend);
  const id = await me.share({ note: "私人说明", folder: "减脂期", bodyWeightKg: 70, items: [{ ...bench, bodyWeight: 70, note: "右肩有伤", image: "abc", rpe: 9 }] });
  const seen = await friend.ok("GET", `people/${me.id}/routines/${id}`);
  assert.deepEqual(Object.keys(seen).sort(), ["at", "id", "items", "name", "owner"]);
  assert.deepEqual(seen.items, [bench]);
  const db = new DatabaseSync(join(s.dataDir, "gymgang.db")), { body } = db.prepare("SELECT body FROM shared_routines WHERE id = ?").get(id) as { body: string };
  db.close();
  assert.deepEqual(JSON.parse(body), { name: "推日", items: [bench] }, "数据库里也没有");
});

test("不合规的被拒绝，边界值能过", async () => {
  // 每分钟的次数有限，多换几个人
  const users = [await person("甲"), await person("乙"), await person("丙")];
  let n = 0;
  const put = (body: unknown) => users[n++ % 3]!.call("PUT", `routines/${randomUUID()}`, body), item = (change: object) => ({ name: "推日", items: [{ ...bench, ...change }] });
  for (const body of [
    {}, { items: [] }, { name: "推日" }, { name: "  ", items: [] }, { name: 3, items: [] }, { name: "字".repeat(61), items: [] }, { name: "推日", items: {} }, { name: "推日", items: ["a"] }, { name: "推日", items: [null] },
    item({ name: "" }), item({ name: "字".repeat(61) }), item({ key: "Bench Press" }), item({ key: "a".repeat(41) }), item({ muscle: "<b>" }), item({ muscle: "" }), item({ mode: 1 }), item({ secondary: "back" }), item({ secondary: Array(14).fill("back") }), item({ secondary: ["a b"] }),
    item({ sets: 0, weightsKg: [] }), item({ sets: 21, weightsKg: [] }), item({ sets: 1.5, weightsKg: [] }), item({ sets: "4", weightsKg: [] }), item({ warmupSets: 11 }), item({ reps: -1 }), item({ reps: 1000 }), item({ durationSeconds: 86_401 }), item({ distanceMeters: 1e7 }), item({ restSeconds: 3601 }), item({ superset: 51 }), item({ weightsKg: undefined }), item({ weightsKg: 60 }), item({ weightsKg: [60] }), item({ weightsKg: [60, 60, 60, 60, 60] }), item({ weightsKg: [60, 60, 60, -1] }), item({ weightsKg: [60, 60, 60, 2001] }), item({ weightsKg: [60, 60, 60, "60"] }), item({ weightsKg: [60, 60, 60, null] }), item({ superset: "x" }),
  ]) assert.deepEqual(code(await put(body)), [400, "bad_request"], JSON.stringify(body).slice(0, 200));
  assert.deepEqual(code(await put({ name: "推日", items: Array(51).fill(bench) })), [400, "too_many_exercises"]);
  const set = { reps: 10, weightKg: 60, durationSeconds: 0, distanceMeters: 0 }, five = Array(5).fill(set);
  for (const each of [null, 5, [], [set], Array(6).fill(set), [...five.slice(1), null], [...five.slice(1), {}], ...[{ reps: -1 }, { reps: 1.5 }, { reps: 1000 }, { weightKg: 2001 }, { weightKg: "60" }, { durationSeconds: 86_401 }, { distanceMeters: -1 }].map((wrong) => [...five.slice(1), { ...set, ...wrong }])]) assert.deepEqual(code(await put(item({ each }))), [400, "bad_request"], JSON.stringify(each));
  assert.equal((await put({ name: "推日", items: Array(50).fill({ ...bench, name: "字".repeat(60), sets: 20, weightsKg: Array(20).fill(2000), warmupSets: 10, reps: 999, distanceMeters: 1234.5, superset: 50, each: Array(30).fill({ reps: 999, weightKg: 1999.123456789, durationSeconds: 86_400, distanceMeters: 999_999.123456 }) }) })).status, 200, "最大的模板也传得上去");
  assert.equal((await put({ name: " 推\u202e日\n\u0007 ", items: [] })).body.name, "推日", "去掉会弄乱显示的字符");
  assert.deepEqual(code(await put({ name: "推日", items: [], padding: "a".repeat(300_000) })), [413, "too_large"]);
  assert.equal((await users[0]!.call("PUT", "routines/not-a-uuid", { name: "推日", items: [] })).status, 404);
});

test("名字过滤屏蔽词，动作名也算；被禁止发布的人不能分享", async () => {
  const me = await person("我");
  assert.deepEqual(code(await me.call("PUT", `routines/${randomUUID()}`, { name: "网络 赌博", items: [bench] })), [422, "blocked_words"]);
  assert.deepEqual(code(await me.call("PUT", `routines/${randomUUID()}`, { name: "推日", items: [bench, { ...own, name: "ＰＯＲＮ" }] })), [422, "blocked_words"]);
  const id = await me.share();
  assert.deepEqual(code(await me.call("PUT", `routines/${id}`, { name: "约炮", items: [bench] })), [422, "blocked_words"]);
  assert.equal((await me.ok("GET", `people/${me.id}/routines/${id}`)).name, "推日", "没改成的不动原来的");
  await me.ok("PUT", `routines/${randomUUID()}`, { name: "练到傻逼", items: [bench] });
  const db = new DatabaseSync(join(s.dataDir, "gymgang.db"));
  db.prepare("UPDATE profiles SET banned = 1 WHERE user_id = ?").run(me.id);
  db.close();
  assert.deepEqual(code(await me.call("PUT", `routines/${id}`, { name: "推日", items: [] })), [403, "banned"]);
  assert.deepEqual(await me.ok("DELETE", `routines/${id}`), {}, "关掉总是可以的");
});

test("每人最多 100 个，翻页不重不漏；改得太快会被拦", async () => {
  const [me, too, friend] = [await person("我"), await person("另一个"), await person("友")];
  await befriend(me, friend); await befriend(too, friend);
  const db = new DatabaseSync(join(s.dataDir, "gymgang.db")), body = JSON.stringify({ name: "推日", items: [] });
  for (let i = 0; i < 99; i++) db.prepare("INSERT INTO shared_routines (user_id, id, at, body) VALUES (?, ?, ?, ?)").run(me.id, randomUUID(), 1000 + i, body);
  db.close();
  const last = await me.share(), other = await too.share();
  assert.deepEqual(code(await me.call("PUT", `routines/${randomUUID()}`, { name: "第 101 个", items: [] })), [409, "too_many_routines"]);
  await me.share({ name: "还能改" }, last);
  assert.equal((await friend.wall(me) as string[]).length, 100);
  const seen: string[] = [];
  for (let before = ""; ;) {
    const page = await friend.ok("GET", `routines?limit=20${before}`);
    seen.push(...page.routines.map((r: Shared) => r.id));
    if (!page.next) break;
    before = `&before=${page.next}`;
  }
  assert.deepEqual([seen.length, new Set(seen).size, seen.slice(0, 2)], [101, 101, [other, last]], "新分享的在前");
  for (const query of ["limit=0", "limit=51", "before=abc"]) assert.equal((await friend.call("GET", `routines?${query}`)).status, 400);
  let status = 200;
  for (let i = 0; i < 130 && status === 200; i++) status = (await too.call("PUT", `routines/${other}`, { name: "推日", items: [] })).status;
  assert.equal(status, 429);
});

test("注销后一起删掉", async () => {
  const [me, friend] = [await person("我"), await person("友")];
  await befriend(me, friend);
  const id = await me.share(), theirs = await friend.share();
  await me.turn(randomUUID(), false);
  await friend.ok("PUT", `people/${me.id}/routines/${id}/favorite`);
  await me.ok("PUT", `people/${friend.id}/routines/${theirs}/favorite`);
  assert.equal((await s.call("DELETE", "/v1/me", { token: me.token })).status, 200);
  assert.deepEqual(await friend.sees(me, id), [false, 404, 404]);
  assert.deepEqual((await friend.ok("GET", "routines/favorites")).routines, []);
  const db = new DatabaseSync(join(s.dataDir, "gymgang.db"));
  for (const table of ["shared_routines", "hidden_routines", "favorite_routines"]) assert.equal((db.prepare(`SELECT count(*) AS n FROM ${table} WHERE user_id = ?`).get(me.id) as { n: number }).n, 0, table);
  assert.equal((db.prepare("SELECT count(*) AS n FROM shared_routines WHERE id = ?").get(theirs) as { n: number }).n, 1, "朋友的还在");
  db.close();
});

test("升级、按说明退回、再升级：训练和朋友圈都在，关掉的还是关着", async () => {
  const p = await startApp(), token = await p.login("old"), id = randomUUID();
  await p.push(token, { id: "a", body: "{}" });
  await p.call("PUT", "/v1/moments/me", { token, body: { name: "老用户" } });
  assert.equal((await p.call("PUT", `/v1/moments/routines/${id}`, { token, body: { name: "推日", items: [] } })).status, 200);
  const off = randomUUID();
  assert.equal((await p.call("PUT", `/v1/moments/routines/${off}`, { token, body: { on: false } })).status, 200);
  await p.app.close();
  // 直接用两份说明里写的语句，免得说明写错了没人发现
  const [zh, en] = ["README.zh-CN.md", "README.md"].map((name) => [...readFileSync(join(import.meta.dirname, "..", name), "utf8").matchAll(/```sql\n([\s\S]*?)```/g)].map((m) => m[1]!));
  assert.deepEqual(zh, en);
  const steps = zh!.filter((sql) => /user_version = [23];/.test(sql));
  assert.equal(steps.length, 2);
  const path = join(p.dataDir, "gymgang.db"), read = (sql: string) => { const d = new DatabaseSync(path); try { return Object.values(d.prepare(sql).get() as object)[0]; } finally { d.close(); } };
  const run = (sql: string) => { const d = new DatabaseSync(path); d.exec(sql); d.close(); };
  assert.equal(read("PRAGMA user_version"), 4);
  run(steps[0]!);
  assert.deepEqual([read("PRAGMA user_version"), read("SELECT count(*) FROM records"), read("SELECT name FROM profiles"), read("SELECT count(*) FROM sqlite_master WHERE name LIKE '%shared_routines%' OR name LIKE '%favorite_routines%'"), read("SELECT id FROM hidden_routines")], [3, 1, "老用户", 0, off]);
  openDB(p.dataDir).close();
  assert.deepEqual([read("PRAGMA user_version"), read("SELECT count(*) FROM records"), read("SELECT name FROM profiles"), read("SELECT count(*) FROM shared_routines"), read("SELECT id FROM hidden_routines")], [4, 1, "老用户", 0, off]);
  // 一路退到没有朋友圈的版本
  steps.forEach(run);
  assert.deepEqual([read("PRAGMA user_version"), read("SELECT count(*) FROM records")], [2, 1]);
  const upgraded = openDB(p.dataDir);
  assert.deepEqual([upgraded.prepare("PRAGMA foreign_key_check").all(), upgraded.prepare("PRAGMA integrity_check").all().map((r) => ({ ...r }))], [[], [{ integrity_check: "ok" }]]);
  upgraded.close();
  assert.deepEqual([read("PRAGMA user_version"), read("SELECT count(*) FROM records")], [4, 1]);
  rmSync(p.dataDir, { recursive: true });
});
