import { type DB, transaction } from "./db.ts";
import type { WordFilter } from "./filter.ts";
import { HttpError } from "./http.ts";
import { blocked, isFriend, type Moments, notFound, notHiddenFromMe, type Page, parseLine, parseNumber, type Person, person, toPerson } from "./moments.ts";

// 给朋友看的训练模板。一份就是一个模板，关掉就删；存进对方训练库的是对方自己的一份，和这里无关。
// 重量、备注、文件夹和图片都不收：下面的 parseRoutine 只留写明的字段。

const MAX_ROUTINES = 50, MAX_ITEMS = 50, MAX_NAME = 60;

type Item = { key: string; name: string; muscle: string; subMuscle: string; secondary: string[]; equipment: string; mode: string; sets: number; warmupSets: number; reps: number; durationSeconds: number; distanceMeters: number; restSeconds: number; superset: number };
type Content = { name: string; items: Item[] };
/** updates：只更新还开着的。另一台设备已经关掉的，不会因为晚到的更新又打开 */
export type RoutineDraft = Content & { updates: boolean };
type Shared = Content & { id: string; owner: Person; at: number };
type Row = Person & { routine_id: string; at: number; body: string };

/** 谁能看：自己，和没被拉黑、没被设成「不让 TA 看」的好友 */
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

  /** 所有好友分享的，新的在前。「不看 TA」的不列 */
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

  /** 编号只在自己名下有意义，用别人的编号也只会存成自己的 */
  save(me: string, id: string, { updates, ...content }: RoutineDraft): Shared {
    if (this.db.prepare("SELECT 1 FROM profiles WHERE user_id = ? AND banned = 1").get(me)) throw new HttpError(403, "banned");
    if (this.filter.blocks(content.name, ...content.items.map((i) => i.name))) throw new HttpError(422, "blocked_words");
    const body = JSON.stringify(content);
    transaction(this.db, () => {
      if (this.db.prepare("UPDATE shared_routines SET body = ? WHERE user_id = ? AND id = ?").run(body, me, id).changes) return;
      if (updates) throw new HttpError(410, "not_shared");
      const { n } = this.db.prepare("SELECT count(*) AS n FROM shared_routines WHERE user_id = ?").get(me) as { n: number };
      if (n >= MAX_ROUTINES) throw new HttpError(409, "too_many_routines");
      let at = Date.now();
      while (this.db.prepare("SELECT 1 FROM shared_routines WHERE at = ?").get(at)) at += 1;
      this.db.prepare("INSERT INTO shared_routines (user_id, id, at, body) VALUES (?, ?, ?, ?)").run(me, id, at, body);
    });
    return this.one(me, me, id);
  }

  /** 本来就没开的也算关好了，客户端可以放心重试 */
  remove(me: string, id: string): void { this.db.prepare("DELETE FROM shared_routines WHERE user_id = ? AND id = ?").run(me, id); }
}

// MARK: 校验请求

const bad = (why: string) => new HttpError(400, "bad_request", why);

/** 肌群、器材这些由 App 定义，以后会增加，这里只管格式 */
function word(value: unknown, pattern = /^[A-Za-z]{1,30}$/): string {
  if (typeof value !== "string" || !pattern.test(value)) throw bad("格式不对");
  return value;
}

function parseItem(value: unknown): Item {
  if (typeof value !== "object" || value === null) throw bad("动作不对");
  const i = value as Record<string, unknown>;
  if (!Array.isArray(i.secondary) || i.secondary.length > 13) throw bad("secondary 不对");
  return {
    key: word(i.key, /^[a-z0-9_]{0,40}$/), name: parseLine(i.name, MAX_NAME), muscle: word(i.muscle), subMuscle: word(i.subMuscle, /^[A-Za-z]{0,30}$/), secondary: i.secondary.map((m) => word(m)), equipment: word(i.equipment), mode: word(i.mode),
    sets: parseNumber(i.sets, 1, 20), warmupSets: parseNumber(i.warmupSets, 0, 10), reps: parseNumber(i.reps, 0, 999), durationSeconds: parseNumber(i.durationSeconds, 0, 86_400),
    distanceMeters: parseNumber(i.distanceMeters, 0, 1_000_000, false), restSeconds: parseNumber(i.restSeconds, 0, 3600), superset: parseNumber(i.superset, 0, MAX_ITEMS),
  };
}

export function parseRoutine(body: Record<string, unknown>): RoutineDraft {
  if (!Array.isArray(body.items)) throw bad("items 不对");
  if (body.items.length > MAX_ITEMS) throw new HttpError(400, "too_many_exercises");
  return { name: parseLine(body.name, MAX_NAME), items: body.items.map(parseItem), updates: body.updates === true };
}
