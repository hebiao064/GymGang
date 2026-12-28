import { type DB, transaction } from "./db.ts";
import type { WordFilter } from "./filter.ts";
import { HttpError } from "./http.ts";
import { blocked, isFriend, type Moments, notFound, notHiddenFromMe, type Page, parseLine, parseNumber, type Person, person, toPerson } from "./moments.ts";

// 给朋友看的训练模板。默认都给看，App 登录后自己传上来；本人可以关掉一个或全部，关掉的在服务器上删掉并记住，
// 别的设备晚到的内容不会又打开。收藏的跟着对方变；对方存成自己的那一份和这里无关。
// 备注和图片都不收：下面的 parseRoutine 只留写明的字段。

const MAX_ROUTINES = 100, MAX_FAVORITES = 200, MAX_HIDDEN = 5000, MAX_ITEMS = 50, MAX_NAME = 60, MAX_KG = 2000;
/** hidden_routines 里表示全部关掉的那一行 */
const ALL = "*";

/** 一组。热身组的重量是 0 表示按正式组算 */
type Each = { reps: number; weightKg: number; durationSeconds: number; distanceMeters: number };
type Item = { key: string; name: string; muscle: string; subMuscle: string; secondary: string[]; equipment: string; mode: string; sets: number; warmupSets: number; reps: number; weightsKg: number[]; durationSeconds: number; distanceMeters: number; restSeconds: number; superset: number; each?: Each[] };
type Content = { name: string; items: Item[] };
type Shared = Content & { id: string; owner: Person; at: number };
type Row = Person & { routine_id: string; at: number; body: string };

/** 谁能看：自己，和没被拉黑、没被设成「不让 TA 看」的朋友 */
const READABLE = `(r.user_id = :me OR (${isFriend("r.user_id")} AND NOT ${blocked("r.user_id")} AND ${notHiddenFromMe("r.user_id")}))`;
const SELECT = `SELECT r.id AS routine_id, r.at, r.body, ${person("a")} FROM shared_routines r JOIN profiles a ON a.user_id = r.user_id WHERE ${READABLE}`;

export class Routines {
  private db: DB;
  private filter: WordFilter;
  private moments: Moments;
  constructor(db: DB, filter: WordFilter, moments: Moments) { this.db = db; this.filter = filter; this.moments = moments; }

  private read(me: string, where: string, params: Record<string, string | number> = {}): Shared[] {
    const rows = this.db.prepare(`${SELECT} AND ${where}`).all({ me, ...params }) as Row[];
    return rows.map((r) => ({ id: r.routine_id, owner: toPerson(r), at: r.at, ...JSON.parse(r.body) as Content }));
  }

  /** 所有朋友的，新的在前。「不看 TA」的不列 */
  friends(me: string, { before, limit }: Page) {
    const routines = this.read(me, "r.user_id <> :me AND NOT EXISTS (SELECT 1 FROM mutes WHERE user_id = :me AND muted_id = r.user_id) AND r.at < :before ORDER BY r.at DESC LIMIT :limit", { before, limit: limit + 1 });
    const more = routines.length > limit;
    if (more) routines.pop();
    return { routines, next: more ? routines.at(-1)!.at : null };
  }

  /** 一个人分享的；看自己的也走这里 */
  of(me: string, owner: string) {
    this.moments.person(me, owner);
    return { routines: this.read(me, "r.user_id = :owner ORDER BY r.at DESC", { owner }) };
  }

  one(me: string, owner: string, id: string): Shared {
    const [routine] = this.read(me, "r.user_id = :owner AND r.id = :id", { owner, id });
    if (!routine) throw notFound();
    return routine;
  }

  // MARK: 自己的

  mine(me: string) {
    const hidden = (this.db.prepare("SELECT id FROM hidden_routines WHERE user_id = ? ORDER BY id").all(me) as { id: string }[]).map((r) => r.id);
    return { on: !hidden.includes(ALL), hidden: hidden.filter((id) => id !== ALL), routines: this.read(me, "r.user_id = :me ORDER BY r.at DESC") };
  }

  /** 总开关。关掉时把给朋友看的都删掉，单个关掉的照旧记着 */
  setAll(me: string, on: boolean) {
    transaction(this.db, () => {
      if (on) this.db.prepare("DELETE FROM hidden_routines WHERE user_id = ? AND id = ?").run(me, ALL);
      else this.hide(me, ALL);
    });
    return this.mine(me);
  }

  /** 只开关一个。打开后由 App 再传内容 */
  setOne(me: string, id: string, on: boolean): void {
    transaction(this.db, () => {
      if (on) { this.db.prepare("DELETE FROM hidden_routines WHERE user_id = ? AND id = ?").run(me, id); return; }
      this.hide(me, id);
      // 只留最近关掉的，免得没完没了地存
      this.db.prepare("DELETE FROM hidden_routines WHERE user_id = :me AND id <> :all AND id NOT IN (SELECT id FROM hidden_routines WHERE user_id = :me AND id <> :all ORDER BY at DESC LIMIT :max)").run({ me, all: ALL, max: MAX_HIDDEN });
    });
  }

  /** 编号只在自己名下有意义，用别人的编号也只会存成自己的。关掉的不收 */
  save(me: string, id: string, content: Content): Shared {
    if (this.db.prepare("SELECT 1 FROM profiles WHERE user_id = ? AND banned = 1").get(me)) throw new HttpError(403, "banned");
    if (this.filter.blocks(content.name, ...content.items.map((i) => i.name))) throw new HttpError(422, "blocked_words");
    const body = JSON.stringify(content);
    transaction(this.db, () => {
      if (this.db.prepare("SELECT 1 FROM hidden_routines WHERE user_id = ? AND id IN (?, ?)").get(me, id, ALL)) throw new HttpError(410, "not_shared");
      if (this.db.prepare("UPDATE shared_routines SET body = ? WHERE user_id = ? AND id = ?").run(body, me, id).changes) return;
      const { n } = this.db.prepare("SELECT count(*) AS n FROM shared_routines WHERE user_id = ?").get(me) as { n: number };
      if (n >= MAX_ROUTINES) throw new HttpError(409, "too_many_routines");
      let at = Date.now();
      while (this.db.prepare("SELECT 1 FROM shared_routines WHERE at = ?").get(at)) at += 1;
      this.db.prepare("INSERT INTO shared_routines (user_id, id, at, body) VALUES (?, ?, ?, ?)").run(me, id, at, body);
    });
    return this.one(me, me, id);
  }

  /** 模板在手机上删掉了。不记成关掉，从备份里恢复回来还会给朋友看；本来就没有的也算成功，客户端可以放心重试 */
  remove(me: string, id: string): void { this.db.prepare("DELETE FROM shared_routines WHERE user_id = ? AND id = ?").run(me, id); }
  private hide(me: string, id: string): void {
    this.db.prepare("DELETE FROM shared_routines WHERE user_id = :me AND (id = :id OR :id = :all)").run({ me, id, all: ALL });
    this.db.prepare("INSERT INTO hidden_routines (user_id, id, at) VALUES (?, ?, ?) ON CONFLICT DO UPDATE SET at = excluded.at").run(me, id, Date.now());
  }

  // MARK: 收藏

  /** 看不到了的顺手拿掉：以后又能看到，也要自己重新收藏 */
  favorites(me: string) {
    const mine = "EXISTS (SELECT 1 FROM favorite_routines f WHERE f.user_id = :me AND f.owner_id = r.user_id AND f.id = r.id)";
    this.db.prepare(`DELETE FROM favorite_routines WHERE user_id = :me AND NOT EXISTS (SELECT 1 FROM shared_routines r WHERE r.user_id = favorite_routines.owner_id AND r.id = favorite_routines.id AND ${READABLE})`).run({ me });
    return { routines: this.read(me, `${mine} ORDER BY (SELECT f.at FROM favorite_routines f WHERE f.user_id = :me AND f.owner_id = r.user_id AND f.id = r.id) DESC, r.at DESC`) };
  }
  favorite(me: string, owner: string, id: string): Shared {
    if (me === owner) throw notFound();
    const routine = this.one(me, owner, id);
    const { n } = this.db.prepare("SELECT count(*) AS n FROM favorite_routines WHERE user_id = ? AND NOT (owner_id = ? AND id = ?)").get(me, owner, id) as { n: number };
    if (n >= MAX_FAVORITES) throw new HttpError(409, "too_many_favorites");
    this.db.prepare("INSERT INTO favorite_routines (user_id, owner_id, id, at) VALUES (?, ?, ?, ?) ON CONFLICT DO NOTHING").run(me, owner, id, Date.now());
    return routine;
  }
  unfavorite(me: string, owner: string, id: string): void { this.db.prepare("DELETE FROM favorite_routines WHERE user_id = ? AND owner_id = ? AND id = ?").run(me, owner, id); }
}

// MARK: 校验请求

const bad = (why: string) => new HttpError(400, "bad_request", why);

/** 肌群、器材这些由 App 定义，以后会增加，这里只管格式 */
function word(value: unknown, pattern = /^[A-Za-z]{1,30}$/): string {
  if (typeof value !== "string" || !pattern.test(value)) throw bad("格式不对");
  return value;
}

function parseEach(value: unknown): Each {
  if (typeof value !== "object" || value === null) throw bad("each 不对");
  const s = value as Record<string, unknown>;
  return { reps: parseNumber(s.reps, 0, 999), weightKg: parseNumber(s.weightKg, 0, MAX_KG, false), durationSeconds: parseNumber(s.durationSeconds, 0, 86_400), distanceMeters: parseNumber(s.distanceMeters, 0, 1_000_000, false) };
}

function parseItem(value: unknown): Item {
  if (typeof value !== "object" || value === null) throw bad("动作不对");
  const i = value as Record<string, unknown>;
  if (!Array.isArray(i.secondary) || i.secondary.length > 13) throw bad("secondary 不对");
  const sets = parseNumber(i.sets, 1, 20), warmupSets = parseNumber(i.warmupSets, 0, 10);
  // 正式组每组的重量，没填的组是 0；都没填就是空的
  if (!Array.isArray(i.weightsKg) || i.weightsKg.length !== 0 && i.weightsKg.length !== sets) throw bad("weightsKg 不对");
  // 各组不一样时才有，热身组在前，每一组都要有；没有的就是每组都按上面那几个数。旧版 App 不认识，只看上面的
  if (i.each !== undefined && (!Array.isArray(i.each) || i.each.length !== warmupSets + sets)) throw bad("each 不对");
  return {
    key: word(i.key, /^[a-z0-9_]{0,40}$/), name: parseLine(i.name, MAX_NAME), muscle: word(i.muscle), subMuscle: word(i.subMuscle, /^[A-Za-z]{0,30}$/), secondary: i.secondary.map((m) => word(m)), equipment: word(i.equipment), mode: word(i.mode),
    sets, warmupSets, reps: parseNumber(i.reps, 0, 999), weightsKg: i.weightsKg.map((kg) => parseNumber(kg, 0, MAX_KG, false)), durationSeconds: parseNumber(i.durationSeconds, 0, 86_400),
    distanceMeters: parseNumber(i.distanceMeters, 0, 1_000_000, false), restSeconds: parseNumber(i.restSeconds, 0, 3600), superset: parseNumber(i.superset, 0, MAX_ITEMS),
    ...(i.each === undefined ? {} : { each: i.each.map(parseEach) }),
  };
}

export function parseRoutine(body: Record<string, unknown>): Content {
  if (!Array.isArray(body.items)) throw bad("items 不对");
  if (body.items.length > MAX_ITEMS) throw new HttpError(400, "too_many_exercises");
  return { name: parseLine(body.name, MAX_NAME), items: body.items.map(parseItem) };
}

export function parseSharing(body: Record<string, unknown>): boolean {
  if (typeof body.on !== "boolean") throw bad("on 不对");
  return body.on;
}
