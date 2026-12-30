import { randomInt } from "node:crypto";
import type { StatementSync } from "node:sqlite";
import { type DB, transaction } from "./db.ts";
import type { WordFilter } from "./filter.ts";
import { HttpError, optionalString } from "./http.ts";

const DAY = 86_400_000;
const MAX_FRIENDS = 2000, MAX_PHOTOS = 9, SHOWN_LIKES = 20, SHOWN_COMMENTS = 50;
/** 一条动态的训练明细最多多少个动作、一个动作多少组、一共多少组、存下来多大 */
const MAX_EXERCISES = 50, MAX_SETS = 100, MAX_ALL_SETS = 500, MAX_DETAIL_BYTES = 64 * 1024;
/** 列表里每条动态最多带几个动作，再多的只给总数 */
const LISTED_MOVES = 12;
/** 这么多个不同的人举报后，公开动态先隐藏，等人处理 */
const HIDE_AFTER = 3;
export const UUID = "[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}";
/** 去掉容易看错的 0 o 1 l i */
const CODE_LETTERS = "23456789abcdefghjkmnpqrstuvwxyz";

type Scope = "public" | "friends" | "only" | "except" | "self";
type Relation = "self" | "friend" | "sent" | "received" | "none";
/** 做完的一组。动作用不到的数是 0；自重动作的重量只是另外加的，辅助动作的是辅助重量 */
type CardSet = { weightKg: number; reps: number; durationSeconds: number; distanceMeters: number; isWarmup: boolean };
/** superset：同一个数字的是一个超级组，轮着做的；没有就不是，旧版 App 发的都没有 */
type CardExercise = { key: string; name: string; equipment: string; mode: string; superset?: number; sets: CardSet[] };
/** 列表里的一个动作：做了什么、正式几组、热身几组。每组多重、几次不在这里；bars 是卡片上每组一根柱子的高度 */
type CardMove = { key: string; name: string; equipment: string; mode: string; superset?: number; sets: number; warmupSets: number; bars?: number[] };
/** exercises 是明细，按训练顺序，旧版 App 发的没有。通知和网页不带它，只用 hasExercises 说有；信息流和个人页再带上 moves，moveCount 是一共几个动作。后三个都是读的时候从明细算的，不存 */
export type Card = { name: string; sets: number; seconds: number; volumeKg: number; lift: string; liftKey: string; equipment: string; mode: string; weightKg: number; reps: number; isPounds: boolean; exercises?: CardExercise[]; hasExercises?: true; moves?: CardMove[]; moveCount?: number };
export type Photo = { sha: string; thumb: string; w: number; h: number };
type Name = { id: string; name: string };
export type Person = Name & { avatar: string | null; relation: Relation };
type Settings = { hidesMine: boolean; mutes: boolean; blocked: boolean };
type Likes = { count: number; mine: boolean; names: Name[] };
type Comment = { id: string; author: Name & { avatar: string | null }; replyTo: Name | null; text: string; at: number; canDelete: boolean };
type Post = { id: string; author: Person; at: number; text: string; card: Card | null; photos: Photo[]; scope: Scope; people: string[]; mentions: Name[]; publishesAt: number | null; likes: Likes; comments: Comment[]; commentCount: number };
type PostRow = Person & { post_id: string; at: number; visible_at: number; text: string; card: string | null; scope: Scope; people: string; mentions: string };
type Params = Record<string, string | number | null>;
export type Page = { before: number; limit: number };
export type Draft = { text: string; card: Card | null; scope: Scope; people: string[]; mentions: string[]; photos: Photo[]; at?: number | undefined; delay: number };
export type Report = { post?: string | undefined; comment?: string | undefined; person?: string | undefined; reason: string; text: string };

// MARK: 谁能看到什么。拼进查询里用：:me 是正在看的人，:now 是现在，p 是动态，a 是作者的资料

export const blocked = (x: string) => `EXISTS (SELECT 1 FROM blocks WHERE (user_id = :me AND blocked_id = ${x}) OR (user_id = ${x} AND blocked_id = :me))`;
/** 违规被禁的人，TA 的东西别人都看不到。解除后自己会回来 */
export const banned = (x: string) => `EXISTS (SELECT 1 FROM profiles WHERE user_id = ${x} AND banned = 1)`;
export const isFriend = (x: string) => `EXISTS (SELECT 1 FROM friends WHERE user_id = :me AND friend_id = ${x})`;
const LISTED = "EXISTS (SELECT 1 FROM json_each(p.people) WHERE value = :me)";
const RECENT = `(a.look_back = 0 OR p.at >= :now - a.look_back * ${DAY})`;
export const notHiddenFromMe = (x: string) => `NOT EXISTS (SELECT 1 FROM friends WHERE user_id = ${x} AND friend_id = :me AND hides_mine = 1)`;
const NOT_HIDDEN_FROM_ME = notHiddenFromMe("p.user_id");
const VISIBLE = `(p.user_id = :me OR (p.state = 'ok' AND a.banned = 0 AND p.visible_at <= :now AND NOT ${blocked("p.user_id")} AND (p.scope = 'public' OR (
  ${RECENT} AND ${isFriend("p.user_id")} AND ${NOT_HIDDEN_FROM_ME} AND CASE p.scope WHEN 'friends' THEN 1 WHEN 'only' THEN ${LISTED} WHEN 'except' THEN NOT ${LISTED} ELSE 0 END))))`;
/** 非公开动态下，互相不是朋友的人看不到对方的赞和评论 */
const shown = (x: string) => `(NOT ${blocked(x)} AND (${x} = :me OR NOT ${banned(x)}) AND (p.scope = 'public' OR :me IN (${x}, p.user_id) OR ${x} = p.user_id OR ${isFriend(x)}))`;
/** 自己举报过的，不再给自己看 */
const reported = (kind: "post" | "comment", x: string) => `EXISTS (SELECT 1 FROM reports WHERE reporter_id = :me AND ${kind}_id = ${x})`;
/** 翻朋友页和主页时才管的：多久以前、不让 TA 看 */
const BROWSABLE = `(p.user_id = :me OR (${RECENT} AND ${NOT_HIDDEN_FROM_ME}))`;

export const person = (a: string) => `${a}.user_id AS id, ${a}.name, ${a}.avatar, CASE WHEN ${a}.user_id = :me THEN 'self' WHEN ${isFriend(`${a}.user_id`)} THEN 'friend'
  WHEN EXISTS (SELECT 1 FROM friend_requests WHERE from_id = :me AND to_id = ${a}.user_id) THEN 'sent'
  WHEN EXISTS (SELECT 1 FROM friend_requests WHERE from_id = ${a}.user_id AND to_id = :me) THEN 'received' ELSE 'none' END AS relation`;
const POSTS = "posts p JOIN profiles a ON a.user_id = p.user_id";
const NOTICES = `notices n JOIN profiles w ON w.user_id = n.actor_id LEFT JOIN posts p ON p.id = n.post_id LEFT JOIN profiles a ON a.user_id = p.user_id LEFT JOIN comments c ON c.id = n.comment_id
  WHERE n.user_id = :me AND NOT ${blocked("n.actor_id")} AND (n.post_id IS NULL OR (${VISIBLE} AND ${shown("n.actor_id")})) AND NOT ${reported("post", "n.post_id")} AND NOT ${reported("comment", "n.comment_id")}`;

export const toPerson = ({ id, name, avatar, relation }: Person): Person => ({ id, name, avatar, relation });
export const notFound = () => new HttpError(404, "not_found");

const toCard = (json: string | null): Card | null => json === null ? null : JSON.parse(json) as Card;
/** 明细只在打开那一条时给，通知和网页用这个 */
function toSummary(json: string | null): Card | null {
  const card = toCard(json);
  if (!card?.exercises) return card;
  const { exercises: _, ...summary } = card;
  return { ...summary, hasExercises: true };
}
/**
 * 卡片上每组一根柱子的高度，1 到 100，每个动作一排，热身在前。只有高低，看不出真实的重量和次数。
 * 重量按整张卡片最重的一组比，开方压缩差距，轻的动作也看得出高低。没有重量的在自己这个动作里比：看次数，计时的看时长，高度取中间；自重看另外加的重量。
 * App 的 SetBars.swift 用同一套算法，两边的测试共用 test/bars.json，要一起改。有不对的数就都不给
 */
export function setBars(exercises: Pick<CardExercise, "mode" | "sets">[]): number[][] | null {
  if (!exercises.every((e) => e.sets.length <= MAX_SETS && e.sets.every((s) => [s.weightKg, s.reps, s.durationSeconds, s.distanceMeters].every((n) => Number.isFinite(n) && n >= 0)))) return null;
  const heaviest = exercises.reduce((top, e) => e.mode === "weightReps" ? e.sets.reduce((kg, s) => Math.max(kg, s.weightKg), top) : top, 0);
  return exercises.map(({ mode, sets }) => {
    const measure = ([...(mode === "bodyweight" ? ["weightKg"] as const : []), "reps", "durationSeconds", "distanceMeters"] as const).find((key) => sets.some((s) => s[key] > 0));
    const most = measure ? Math.max(...sets.map((s) => s[measure])) : 0;
    return [...sets.filter((s) => s.isWarmup), ...sets.filter((s) => !s.isWarmup)].map((s) =>
      Math.round(mode === "weightReps" && s.weightKg > 0 ? 15 + 85 * Math.sqrt(s.weightKg / heaviest) : measure ? 35 + 30 * s[measure] / most : 50));
  });
}
/** 信息流和个人页用这个：摘要，加上练了哪些动作、各做了几组 */
function toListed(json: string | null): Card | null {
  const card = toCard(json);
  if (!card?.exercises) return card;
  const { exercises, ...summary } = card;
  // 存下来的都检查过；万一坏了，只有这一条少了清单，不能让整页读不出来
  if (!Array.isArray(exercises) || !exercises.every((e) => Array.isArray(e?.sets) && e.sets.every((s) => s))) return { ...summary, hasExercises: true };
  const bars = setBars(exercises);
  const moves = exercises.slice(0, LISTED_MOVES).map(({ key, name, equipment, mode, superset, sets }, i): CardMove => {
    const warmupSets = sets.filter((s) => s.isWarmup).length;
    return { key, name, equipment, mode, ...(superset ? { superset } : {}), sets: sets.length - warmupSets, warmupSets, ...(bars ? { bars: bars[i]! } : {}) };
  });
  return { ...summary, hasExercises: true, moves, moveCount: exercises.length };
}

export class Moments {
  private db: DB;
  private filter: WordFilter;
  private statements = new Map<string, StatementSync>();
  constructor(db: DB, filter: WordFilter) { this.db = db; this.filter = filter; }

  private prepare(sql: string): StatementSync {
    let statement = this.statements.get(sql);
    if (!statement) {
      statement = this.db.prepare(sql);
      // 上面的片段不一定每个参数都用到
      statement.setAllowUnknownNamedParameters(true);
      this.statements.set(sql, statement);
    }
    return statement;
  }
  private all<T>(sql: string, me: string, params: Params = {}): T[] { return this.prepare(sql).all({ me, now: Date.now(), ...params }) as T[]; }
  private one<T>(sql: string, me: string, params: Params = {}): T | undefined { return this.prepare(sql).get({ me, now: Date.now(), ...params }) as T | undefined; }
  private run(sql: string, me: string, params: Params = {}): number { return Number(this.prepare(sql).run({ me, now: Date.now(), ...params }).changes); }
  private count(sql: string, me: string, params: Params = {}): number { return this.one<{ n: number }>(`SELECT count(*) AS n FROM ${sql}`, me, params)!.n; }

  // MARK: 我

  /** 每个接口都先走这里，第一次用时建资料 */
  ensure(me: string): void {
    if (this.one("SELECT 1 FROM profiles WHERE user_id = :me", me)) return;
    const code = Array.from({ length: 10 }, () => CODE_LETTERS[randomInt(CODE_LETTERS.length)]).join("");
    this.run("INSERT OR IGNORE INTO profiles (user_id, code) VALUES (:me, :code)", me, { code });
  }

  me(me: string) {
    const profile = this.one("SELECT user_id AS id, name, avatar, code, look_back AS lookBackDays FROM profiles WHERE user_id = :me", me);
    return { profile, unread: this.unread(me), friends: this.count("friends WHERE user_id = :me", me), requests: this.count("friend_requests WHERE to_id = :me", me) };
  }

  update(me: string, body: Record<string, unknown>) {
    const name = body.name === undefined ? undefined : parseLine(body.name, 30), { avatar, lookBackDays } = body;
    if (name !== undefined || avatar) this.needAllowed(me);
    if (name) this.filter.check("public", name);
    if (lookBackDays !== undefined && ![0, 3, 30, 180].includes(lookBackDays as number)) throw new HttpError(400, "bad_request", "lookBackDays 不对");
    transaction(this.db, () => {
      if (name !== undefined) this.run("UPDATE profiles SET name = :name WHERE user_id = :me", me, { name });
      if (lookBackDays !== undefined) this.run("UPDATE profiles SET look_back = :days WHERE user_id = :me", me, { days: lookBackDays as number });
      if (avatar === undefined) return;
      const old = this.one<{ avatar: string | null }>("SELECT avatar FROM profiles WHERE user_id = :me", me)!.avatar;
      if (avatar !== null) this.needBlobs(me, [parseSha(avatar)]);
      this.run("UPDATE profiles SET avatar = :avatar WHERE user_id = :me", me, { avatar: avatar as string | null });
      if (old && old !== avatar) this.release(me, [old]);
    });
    return this.me(me);
  }

  /** 被禁的人不能再发东西、改名字和头像、加人 */
  private needAllowed(me: string): void { if (this.one("SELECT 1 FROM profiles WHERE user_id = :me AND banned = 1", me)) throw new HttpError(403, "banned"); }

  private needBlobs(me: string, shas: string[]): void {
    const { n } = this.one<{ n: number }>("SELECT count(*) AS n FROM json_each(:shas) s WHERE NOT EXISTS (SELECT 1 FROM blobs WHERE user_id = :me AND sha = s.value)", me, { shas: JSON.stringify(shas) })!;
    if (n) throw new HttpError(409, "missing_blobs");
  }
  /** 不再用的图片从现在起留一天，由 Sync.sweep 清掉 */
  private release(me: string, shas: string[]): void { this.run("UPDATE blobs SET created_at = :now WHERE user_id = :me AND sha IN (SELECT value FROM json_each(:shas))", me, { shas: JSON.stringify(shas) }); }

  // MARK: 看动态

  feed(me: string, tab: string, page: Page) {
    const mutes = "NOT EXISTS (SELECT 1 FROM mutes WHERE user_id = :me AND muted_id = p.user_id)";
    const where = tab === "plaza" ? `p.scope = 'public' AND p.visible_at <= :now AND ${mutes}`
      : `p.user_id IN (SELECT friend_id FROM friends WHERE user_id = :me UNION ALL SELECT :me) AND ${BROWSABLE} AND ${mutes}`;
    return { ...this.page(me, where, page), unread: this.unread(me) };
  }

  personPosts(me: string, id: string, page: Page) {
    this.person(me, id);
    return this.page(me, `p.user_id = :id AND ${BROWSABLE}`, page, { id });
  }

  post(me: string, id: string): Post {
    const post = this.posts(me, "p.id = :id", { id }, toCard)[0];
    if (!post) throw notFound();
    return post;
  }

  private page(me: string, where: string, { before, limit }: Page, params: Params = {}) {
    // 多取一条，才知道后面还有没有
    const posts = this.posts(me, `${where} AND NOT ${reported("post", "p.id")} AND p.at < :before`, { ...params, before, limit: limit + 1 }), more = posts.length > limit;
    if (more) posts.pop();
    return { posts, next: more ? posts.at(-1)!.at : null };
  }

  /** 照片、赞、评论各查一次，不按动态一条条查 */
  private posts(me: string, where: string, params: Params, card = toListed): Post[] {
    const now = Date.now();
    const rows = this.all<PostRow>(`SELECT p.id AS post_id, p.at, p.visible_at, p.text, p.card, p.scope, p.people, p.mentions, ${person("a")} FROM ${POSTS}
      WHERE ${VISIBLE} AND ${where} ORDER BY p.at DESC LIMIT :limit`, me, { limit: 1, ...params, now });
    if (!rows.length) return [];
    const ids = JSON.stringify(rows.map((r) => r.post_id)), IN = "IN (SELECT value FROM json_each(:ids))";
    const photos = group(this.all<Photo & { post_id: string }>(`SELECT post_id, sha, thumb, w, h FROM post_photos WHERE post_id ${IN} ORDER BY post_id, idx`, me, { ids }));
    const likes = this.likes(me, ids);
    const comments = group(this.all<CommentRow>(`SELECT * FROM (${COMMENTS} WHERE c.post_id ${IN} AND ${shown("c.user_id")} AND NOT ${reported("comment", "c.id")}) WHERE i <= ${SHOWN_COMMENTS} ORDER BY i DESC`, me, { ids }));
    const mentioned = JSON.stringify(rows.flatMap((r) => r.relation === "self" ? JSON.parse(r.mentions) as string[] : r.mentions.includes(me) ? [me] : []));
    const names = new Map(this.all<Name>("SELECT user_id AS id, name FROM profiles WHERE user_id IN (SELECT value FROM json_each(:mentioned))", me, { mentioned }).map((n) => [n.id, n]));
    return rows.map((r): Post => {
      const mine = r.relation === "self", said = comments.get(r.post_id) ?? [];
      const mentions = (JSON.parse(r.mentions) as string[]).filter((id) => mine || id === me).flatMap((id) => names.get(id) ?? []).map(({ id, name }) => ({ id, name }));
      return {
        id: r.post_id, author: toPerson(r), at: r.at, text: r.text, card: card(r.card),
        photos: (photos.get(r.post_id) ?? []).map(({ sha, thumb, w, h }) => ({ sha, thumb, w, h })),
        // 别人只需要知道是不是公开的，不能知道自己被怎么分的组
        scope: mine || r.scope === "public" ? r.scope : "friends", people: mine ? JSON.parse(r.people) as string[] : [], mentions,
        publishesAt: mine && r.visible_at > now ? r.visible_at : null,
        likes: likes.get(r.post_id) ?? { count: 0, mine: false, names: [] }, comments: said.map(toComment), commentCount: said[0]?.n ?? 0,
      };
    });
  }

  private likes(me: string, ids: string): Map<string, Likes> {
    type Row = Name & { post_id: string; n: number; mine: number };
    const rows = group(this.all<Row>(`SELECT * FROM (
      SELECT l.post_id, l.user_id AS id, w.name, count(*) OVER (PARTITION BY l.post_id) AS n, max(l.user_id = :me) OVER (PARTITION BY l.post_id) AS mine,
        row_number() OVER (PARTITION BY l.post_id ORDER BY l.user_id = :me DESC, ${isFriend("l.user_id")} DESC, l.at, l.rowid) AS i
      FROM likes l JOIN profiles w ON w.user_id = l.user_id JOIN posts p ON p.id = l.post_id WHERE l.post_id IN (SELECT value FROM json_each(:ids)) AND ${shown("l.user_id")}
    ) WHERE i <= ${SHOWN_LIKES} ORDER BY i`, me, { ids }));
    return new Map([...rows].map(([id, all]) => [id, { count: all[0]!.n, mine: Boolean(all[0]!.mine), names: all.map(({ id, name }) => ({ id, name })) }]));
  }

  /** 看得到这条动态、动态里也确实有这张图，才知道去谁的文件夹里读 */
  photoOwner(me: string, id: string, sha: string): string {
    const row = this.one<{ user_id: string }>(`SELECT p.user_id FROM ${POSTS} WHERE p.id = :id AND ${VISIBLE} AND EXISTS (SELECT 1 FROM post_photos WHERE post_id = p.id AND :sha IN (sha, thumb))`, me, { id, sha });
    if (!row) throw notFound();
    return row.user_id;
  }
  avatarOwner(me: string, id: string, sha: string): string {
    if (!this.one(`SELECT 1 FROM profiles WHERE user_id = :id AND avatar = :sha AND NOT ${blocked(":id")}`, me, { id, sha })) throw notFound();
    return id;
  }

  // MARK: 发动态

  save(me: string, id: string, draft: Draft): Post {
    const { text, scope, photos } = draft, card = this.withExercises(me, id, draft.card), now = Date.now(), shas = photos.flatMap((p) => [p.sha, p.thumb]);
    if (!text && !card && !photos.length) throw new HttpError(400, "bad_request", "没有内容");
    this.needAllowed(me);
    // 只有自己看的不用查，改成给别人看时再查
    if (scope !== "self") this.filter.check(scope === "public" ? "public" : "friends", text, card?.name ?? "", card?.lift ?? "", ...(card?.exercises ?? []).map((e) => e.name));
    transaction(this.db, () => {
      const old = this.one<{ user_id: string; visible_at: number; scope: Scope }>("SELECT user_id, visible_at, scope FROM posts WHERE id = :id", me, { id });
      if (old && old.user_id !== me) throw new HttpError(409, "conflict");
      if (this.one("SELECT 1 FROM deleted_posts WHERE user_id = :me AND id = :id", me, { id })) throw new HttpError(410, "deleted");
      // 朋友当时是在朋友之间说的，不能跟着一起公开
      if (old && old.scope !== "public" && scope === "public" && this.hasOthers(me, id)) throw new HttpError(409, "has_replies");
      this.needBlobs(me, shas);
      const friends = new Set(this.all<{ friend_id: string }>("SELECT friend_id FROM friends WHERE user_id = :me", me).map((f) => f.friend_id));
      const mentions = draft.mentions.filter((x) => friends.has(x)), people = scope === "only" || scope === "except" ? draft.people.filter((x) => friends.has(x)) : [];
      // 别人已经看到的，不能因为改了一下又藏起来
      const visibleAt = old && old.visible_at <= now ? old.visible_at : now + draft.delay * 1000;
      const values = { id, now, visibleAt, text, card: card && JSON.stringify(card), scope, people: JSON.stringify(people), mentions: JSON.stringify(mentions) };
      if (old) {
        this.run("UPDATE posts SET visible_at = :visibleAt, text = :text, card = :card, scope = :scope, people = :people, mentions = :mentions WHERE id = :id", me, values);
      } else {
        let at = Math.min(now, Math.max(now - 30 * DAY, draft.at ?? now));
        while (this.one("SELECT 1 FROM posts WHERE at = :at", me, { at })) at += 1;
        this.run("INSERT INTO posts (id, user_id, at, visible_at, text, card, scope, people, mentions) VALUES (:id, :me, :at, :visibleAt, :text, :card, :scope, :people, :mentions)", me, { ...values, at });
      }
      this.setPhotos(me, id, photos);
      // 还没公开的先不提醒；已经提醒过的不重复
      this.run("DELETE FROM notices WHERE post_id = :id AND kind = 'mention' AND (at > :now OR user_id NOT IN (SELECT value FROM json_each(:mentions)))", me, values);
      for (const to of mentions) if (!this.one("SELECT 1 FROM notices WHERE post_id = :id AND kind = 'mention' AND user_id = :to", me, { id, to })) this.notify(to, "mention", me, Math.max(visibleAt, now), id);
    });
    return this.post(me, id);
  }

  /** 列表里的卡片和旧版 App 都不带明细，用它们改动态时，原来有的留着。原来没有的不补 */
  private withExercises(me: string, id: string, card: Card | null): Card | null {
    if (!card || card.exercises) return card;
    const exercises = toCard(this.one<{ card: string | null }>("SELECT card FROM posts WHERE id = :id AND user_id = :me", me, { id })?.card ?? null)?.exercises;
    return exercises ? { ...card, exercises } : card;
  }

  /** 有别人的赞、评论，或自己的回复里带着别人的名字 */
  private hasOthers(me: string, id: string): boolean {
    return Boolean(this.one("SELECT 1 FROM likes WHERE post_id = :id AND user_id <> :me UNION ALL SELECT 1 FROM comments WHERE post_id = :id AND (user_id <> :me OR reply_user <> :me)", me, { id }));
  }

  private setPhotos(me: string, id: string, photos: Photo[]): void {
    this.release(me, this.all<Photo>("SELECT sha, thumb FROM post_photos WHERE post_id = :id", me, { id }).flatMap((p) => [p.sha, p.thumb]));
    this.run("DELETE FROM post_photos WHERE post_id = :id", me, { id });
    photos.forEach((p, idx) => this.run("INSERT INTO post_photos (post_id, idx, user_id, sha, thumb, w, h) VALUES (:id, :idx, :me, :sha, :thumb, :w, :h)", me, { id, idx, ...p }));
  }

  /** 已经没有的也算删掉了，客户端可以放心重试 */
  remove(me: string, id: string): void {
    transaction(this.db, () => {
      const owner = this.one<{ user_id: string }>("SELECT user_id FROM posts WHERE id = :id", me, { id })?.user_id;
      if (owner && owner !== me) throw notFound();
      // 还没传上来的也记下，免得排在后面的又把它建出来
      this.run("INSERT OR IGNORE INTO deleted_posts VALUES (:me, :id)", me, { id });
      if (!owner) return;
      this.setPhotos(me, id, []);
      this.run("DELETE FROM posts WHERE id = :id", me, { id });
    });
  }

  // MARK: 赞和评论

  like(me: string, id: string, isOn: boolean): { likes: Likes } {
    const author = this.post(me, id).author.id;
    transaction(this.db, () => {
      if (isOn) {
        if (this.run("INSERT OR IGNORE INTO likes VALUES (:id, :me, :now)", me, { id })) this.notify(author, "like", me, Date.now(), id);
      } else {
        this.run("DELETE FROM likes WHERE post_id = :id AND user_id = :me", me, { id });
        this.run("DELETE FROM notices WHERE post_id = :id AND kind = 'like' AND actor_id = :me", me, { id });
      }
    });
    return { likes: this.likes(me, JSON.stringify([id])).get(id) ?? { count: 0, mine: false, names: [] } };
  }

  comment(me: string, id: string, commentID: string, text: string, replyTo: string | undefined): Comment {
    const { author, scope } = this.post(me, id);
    this.needAllowed(me);
    this.filter.check(scope === "public" ? "public" : "friends", text);
    const find = (which: string, where = "") => this.one<CommentRow>(`${COMMENTS} WHERE c.id = :which AND c.post_id = :id ${where}`, me, { id, which });
    transaction(this.db, () => {
      if (find(commentID, "AND c.user_id = :me")) return;
      if (this.one("SELECT 1 FROM comments WHERE id = :commentID", me, { commentID })) throw new HttpError(409, "conflict");
      // 要回复的那条刚好被删了，就当成普通评论
      const to = replyTo ? find(replyTo, `AND ${shown("c.user_id")}`)?.user_id ?? null : null;
      this.run("INSERT INTO comments (id, post_id, user_id, reply_user, text, at) VALUES (:commentID, :id, :me, :to, :text, :now)", me, { commentID, id, to, text });
      if (to) this.notify(to, "reply", me, Date.now(), id, commentID);
      if (to !== author.id) this.notify(author.id, "comment", me, Date.now(), id, commentID);
    });
    return toComment(find(commentID)!);
  }

  removeComment(me: string, id: string, commentID: string): void {
    this.run("DELETE FROM comments WHERE id = :commentID AND post_id = :id AND (user_id = :me OR EXISTS (SELECT 1 FROM posts WHERE id = :id AND user_id = :me))", me, { id, commentID });
  }

  // MARK: 通知

  private notify(to: string, kind: string, me: string, at: number, post: string | null = null, comment: string | null = null): void {
    if (to === me) return;
    // 时间是翻页的游标，同一个人的不能重复
    while (this.one("SELECT 1 FROM notices WHERE user_id = :to AND at = :at", me, { to, at })) at += 1;
    this.run("INSERT INTO notices (user_id, kind, actor_id, post_id, comment_id, at) VALUES (:to, :kind, :me, :post, :comment, :at)", me, { to, kind, post, comment, at });
  }

  private unread(me: string): number { return this.count(`${NOTICES} AND n.read = 0`, me); }

  notices(me: string, { before, limit }: Page) {
    type Row = Person & { notice_id: number; kind: string; at: number; read: number; said: string | null; post_id: string | null; text: string; card: string | null; thumb: string | null };
    const rows = this.all<Row>(`SELECT n.id AS notice_id, n.kind, n.at, n.read, c.text AS said, n.post_id, p.text, p.card, (SELECT thumb FROM post_photos WHERE post_id = n.post_id AND idx = 0) AS thumb, ${person("w")}
      FROM ${NOTICES} AND n.at < :before ORDER BY n.at DESC LIMIT :limit`, me, { before, limit: limit + 1 });
    const more = rows.length > limit;
    if (more) rows.pop();
    const notices = rows.map((r) => ({
      id: String(r.notice_id), kind: r.kind, person: toPerson(r), text: r.said ?? "", at: r.at, isRead: Boolean(r.read),
      post: r.post_id && { id: r.post_id, text: r.text, thumb: r.thumb, card: toSummary(r.card) },
    }));
    return { notices, next: more ? notices.at(-1)!.at : null };
  }

  markRead(me: string, upTo: number): { unread: number } {
    this.run("UPDATE notices SET read = 1 WHERE user_id = :me AND at <= min(:upTo, :now) AND read = 0", me, { upTo });
    return { unread: this.unread(me) };
  }

  // MARK: 朋友

  /** 拉黑了我的人看不到；我拉黑的还能打开，不然没法解除 */
  person(me: string, id: string) {
    const row = this.one<Person & Settings & { since: number | null }>(`SELECT ${person("a")}, ${SETTINGS} FROM profiles a LEFT JOIN friends f ON f.user_id = :me AND f.friend_id = a.user_id
      WHERE a.user_id = :id AND NOT EXISTS (SELECT 1 FROM blocks WHERE user_id = :id AND blocked_id = :me)`, me, { id });
    if (!row) throw notFound();
    return { person: toPerson(row), since: row.since, settings: toSettings(row) };
  }

  byCode(me: string, code: string): { person: Person } {
    const row = this.one<Person>(`SELECT ${person("a")} FROM profiles a WHERE a.code = :code AND NOT ${blocked("a.user_id")}`, me, { code });
    if (!row) throw notFound();
    return { person: toPerson(row) };
  }

  setSettings(me: string, id: string, body: Record<string, unknown>): Settings {
    for (const key of ["hidesMine", "mutes", "blocked"]) if (body[key] !== undefined && typeof body[key] !== "boolean") throw new HttpError(400, "bad_request", `${key} 不对`);
    if (id === me) throw new HttpError(400, "bad_request", "不能设置自己");
    this.person(me, id);
    transaction(this.db, () => {
      if (body.hidesMine !== undefined) this.run("UPDATE friends SET hides_mine = :on WHERE user_id = :me AND friend_id = :id", me, { id, on: Number(body.hidesMine) });
      if (body.mutes !== undefined) this.run(body.mutes ? "INSERT OR IGNORE INTO mutes VALUES (:me, :id)" : "DELETE FROM mutes WHERE user_id = :me AND muted_id = :id", me, { id });
      if (body.blocked !== undefined) this.run(body.blocked ? "INSERT OR IGNORE INTO blocks VALUES (:me, :id)" : "DELETE FROM blocks WHERE user_id = :me AND blocked_id = :id", me, { id });
      if (body.blocked) this.separate(me, id);
    });
    return this.person(me, id).settings;
  }

  friends(me: string) {
    const friends = this.all<Person & Settings & { since: number }>(`SELECT ${person("a")}, ${SETTINGS} FROM friends f JOIN profiles a ON a.user_id = f.friend_id WHERE f.user_id = :me ORDER BY a.name, f.since`, me);
    const requests = this.all<Person & { at: number }>(`SELECT ${person("a")}, r.at FROM friend_requests r JOIN profiles a ON a.user_id = r.from_id WHERE r.to_id = :me ORDER BY r.at DESC`, me);
    const others = this.all<Person>(`SELECT ${person("a")} FROM blocks b JOIN profiles a ON a.user_id = b.blocked_id WHERE b.user_id = :me ORDER BY a.name`, me);
    return { friends: friends.map((f) => ({ person: toPerson(f), since: f.since, settings: toSettings(f) })), requests: requests.map((r) => ({ person: toPerson(r), at: r.at })), blocked: others.map(toPerson) };
  }

  /** 申请加朋友；对方已经申请过我，就直接成为朋友 */
  request(me: string, id: string): { relation: Relation } {
    const { relation } = this.reachable(me, id);
    if (relation === "received") return this.accept(me, id);
    if (relation !== "none") return { relation };
    this.needAllowed(me);
    this.checkRoom(me, me);
    transaction(this.db, () => {
      this.run("INSERT INTO friend_requests VALUES (:me, :id, :now)", me, { id });
      this.notify(id, "request", me, Date.now());
    });
    return { relation: "sent" };
  }

  accept(me: string, id: string): { relation: Relation } {
    const { relation } = this.reachable(me, id);
    if (relation === "friend") return { relation };
    if (relation !== "received") throw notFound();
    this.checkRoom(me, me);
    this.checkRoom(me, id);
    transaction(this.db, () => {
      this.run("DELETE FROM friend_requests WHERE from_id = :id AND to_id = :me", me, { id });
      this.run("INSERT INTO friends (user_id, friend_id, since) VALUES (:me, :id, :now), (:id, :me, :now)", me, { id });
      this.notify(id, "accept", me, Date.now());
    });
    return { relation: "friend" };
  }

  /** 删朋友、撤回申请、拒绝申请 */
  leave(me: string, id: string): { relation: Relation } {
    transaction(this.db, () => this.separate(me, id));
    return { relation: id === me ? "self" : "none" };
  }

  private separate(me: string, id: string): void {
    this.run("DELETE FROM friends WHERE (user_id = :me AND friend_id = :id) OR (user_id = :id AND friend_id = :me)", me, { id });
    this.run("DELETE FROM friend_requests WHERE (from_id = :me AND to_id = :id) OR (from_id = :id AND to_id = :me)", me, { id });
    this.run("DELETE FROM notices WHERE kind IN ('request', 'accept') AND ((user_id = :me AND actor_id = :id) OR (user_id = :id AND actor_id = :me))", me, { id });
  }
  private reachable(me: string, id: string): Person {
    const { person, settings } = this.person(me, id);
    if (settings.blocked) throw notFound();
    return person;
  }
  private checkRoom(me: string, id: string): void { if (this.count("friends WHERE user_id = :id", me, { id }) >= MAX_FRIENDS) throw new HttpError(409, "friends_full"); }

  // MARK: 举报

  report(me: string, { post, comment, person, reason, text }: Report): void {
    if (post) this.post(me, post);
    if (comment && !this.one(`SELECT 1 FROM comments c JOIN posts p ON p.id = c.post_id JOIN profiles a ON a.user_id = p.user_id WHERE c.id = :comment AND ${VISIBLE} AND ${shown("c.user_id")}`, me, { comment })) throw notFound();
    if (person) this.person(me, person);
    const target = { post: post ?? null, comment: comment ?? null, person: person ?? null };
    transaction(this.db, () => {
      // 同一个人反复举报只算一次
      this.run("DELETE FROM reports WHERE reporter_id = :me AND handled = 0 AND post_id IS :post AND comment_id IS :comment AND person_id IS :person", me, target);
      this.run("INSERT INTO reports (reporter_id, post_id, comment_id, person_id, reason, text, at) VALUES (:me, :post, :comment, :person, :reason, :text, :now)", me, { ...target, reason, text });
      if (post && this.count("(SELECT DISTINCT reporter_id FROM reports WHERE post_id = :post AND handled = 0)", me, target) >= HIDE_AFTER) this.run("UPDATE posts SET state = 'hidden' WHERE id = :post AND scope = 'public'", me, target);
    });
  }

  // MARK: 网页，不用登录

  publicPost(id: string): { author: string; text: string; card: Card | null } | undefined {
    const row = this.one<{ name: string; text: string; card: string | null }>(`SELECT a.name, p.text, p.card FROM ${POSTS} WHERE p.id = :id AND p.scope = 'public' AND p.state = 'ok' AND a.banned = 0 AND p.visible_at <= :now`, "", { id });
    return row && { author: row.name, text: row.text, card: toSummary(row.card) };
  }
  inviter(code: string): string | undefined { return this.one<{ name: string }>("SELECT name FROM profiles WHERE code = :code AND banned = 0", "", { code })?.name; }
}

const SETTINGS = `f.since, coalesce(f.hides_mine, 0) AS hidesMine, EXISTS (SELECT 1 FROM mutes WHERE user_id = :me AND muted_id = a.user_id) AS mutes, EXISTS (SELECT 1 FROM blocks WHERE user_id = :me AND blocked_id = a.user_id) AS blocked`;
const toSettings = (s: Settings): Settings => ({ hidesMine: Boolean(s.hidesMine), mutes: Boolean(s.mutes), blocked: Boolean(s.blocked) });

type CommentRow = { id: string; post_id: string; user_id: string; name: string; avatar: string | null; reply_user: string | null; reply_name: string | null; text: string; at: number; can_delete: number; n: number };
/** 看不到的人，回复里也不出现 TA 的名字 */
const COMMENTS = `SELECT c.id, c.post_id, c.user_id, w.name, w.avatar, c.reply_user, iif(${shown("c.reply_user")}, r.name, NULL) AS reply_name, c.text, c.at, :me IN (c.user_id, p.user_id) AS can_delete,
    count(*) OVER (PARTITION BY c.post_id) AS n, row_number() OVER (PARTITION BY c.post_id ORDER BY c.at DESC, c.rowid DESC) AS i
  FROM comments c JOIN profiles w ON w.user_id = c.user_id LEFT JOIN profiles r ON r.user_id = c.reply_user JOIN posts p ON p.id = c.post_id`;
const toComment = (c: CommentRow): Comment => ({
  id: c.id, author: { id: c.user_id, name: c.name, avatar: c.avatar }, replyTo: c.reply_user && c.reply_name !== null ? { id: c.reply_user, name: c.reply_name } : null, text: c.text, at: c.at, canDelete: Boolean(c.can_delete),
});

function group<T extends { post_id: string }>(rows: T[]): Map<string, T[]> {
  const groups = new Map<string, T[]>();
  for (const row of rows) { const all = groups.get(row.post_id); if (all) all.push(row); else groups.set(row.post_id, [row]); }
  return groups;
}

// MARK: 校验请求

const bad = (why: string) => new HttpError(400, "bad_request", why);
/** 换行留着；其他控制字符和改变文字方向的字符会让别人的内容显示错乱 */
const clean = (text: string) => text.replace(/\r\n?/g, "\n").replace(/[\u0000-\u0009\u000b-\u001f\u007f-\u009f\u202a-\u202e\u2066-\u2069]/g, "").trim();
const length = (text: string) => [...text].length;

/** 名字这样的一行字，不能是空的 */
export function parseLine(value: unknown, max: number): string {
  const name = typeof value === "string" ? clean(value.replace(/\s+/g, " ")) : "";
  if (!name || length(name) > max) throw bad("name 不对");
  return name;
}
export function parseText(value: unknown, max: number): string {
  if (typeof value !== "string") throw bad("text 不对");
  const text = clean(value);
  if (length(text) > max) throw bad("text 太长");
  return text;
}
function parseSha(value: unknown): string {
  if (typeof value !== "string" || !/^[0-9a-f]{64}$/.test(value)) throw bad("sha 不对");
  return value;
}
function parseIDs(value: unknown): string[] {
  if (value === undefined) return [];
  if (!Array.isArray(value) || value.length > MAX_FRIENDS || !value.every((id) => typeof id === "string" && new RegExp(`^${UUID}$`).test(id))) throw bad("id 不对");
  return [...new Set(value as string[])];
}
export function parseNumber(value: unknown, min: number, max: number, isWhole = true): number {
  if (typeof value !== "number" || !Number.isFinite(value) || value < min || value > max || (isWhole && !Number.isInteger(value))) throw bad("数字不对");
  return value;
}

/** 肌群、器材这些由 App 定义，以后会增加，这里只管格式 */
export function word(value: unknown, pattern = /^[A-Za-z]{1,30}$/): string {
  if (typeof value !== "string" || !pattern.test(value)) throw bad("格式不对");
  return value;
}

/** 没有的数算 0 */
const numbers = (from: Record<string, unknown>) => (key: string, max: number, isWhole = true) => from[key] === undefined ? 0 : parseNumber(from[key], 0, max, isWhole);

function parseExercise(value: unknown): CardExercise {
  const exercise = record(value), { key, name, equipment, mode, sets } = exercise, superset = numbers(exercise)("superset", MAX_EXERCISES);
  if (!Array.isArray(sets) || !sets.length || sets.length > MAX_SETS) throw bad("sets 不对");
  return {
    key: word(key, /^[a-z0-9_]{0,40}$/), name: parseLine(name, 80), equipment: word(equipment), mode: word(mode), ...(superset ? { superset } : {}),
    sets: sets.map((value) => {
      const set = record(value), number = numbers(set);
      return { weightKg: number("weightKg", 5000, false), reps: number("reps", 100_000), durationSeconds: number("durationSeconds", 86_400), distanceMeters: number("distanceMeters", 1_000_000, false), isWarmup: set.isWarmup === true };
    }),
  };
}

function parseExercises(value: unknown): CardExercise[] {
  if (!Array.isArray(value) || value.length > MAX_EXERCISES) throw bad("exercises 不对");
  const exercises = value.map(parseExercise);
  // 只剩一个动作的不算超级组
  for (const e of exercises) if (e.superset && !exercises.some((other) => other !== e && other.superset === e.superset)) delete e.superset;
  if (exercises.reduce((n, e) => n + e.sets.length, 0) > MAX_ALL_SETS || Buffer.byteLength(JSON.stringify(exercises)) > MAX_DETAIL_BYTES) throw bad("exercises 太大");
  return exercises;
}

function record(value: unknown): Record<string, unknown> {
  if (typeof value !== "object" || value === null) throw bad("格式不对");
  return value as Record<string, unknown>;
}

/** 只留这些，别的都不收，体重、心率、位置、备注不可能混进来 */
function parseCard(value: unknown): Card | null {
  if (value === undefined || value === null) return null;
  const c = record(value), exercises = c.exercises === undefined || c.exercises === null ? [] : parseExercises(c.exercises);
  const text = (key: string) => [...clean(typeof c[key] === "string" ? c[key] : "").replace(/\n/g, " ")].slice(0, 80).join("");
  const number = numbers(c);
  return {
    name: text("name"), sets: number("sets", 1000), seconds: number("seconds", 7 * 86_400), volumeKg: number("volumeKg", 10_000_000, false), lift: text("lift"), liftKey: text("liftKey"),
    equipment: text("equipment"), mode: text("mode"), weightKg: number("weightKg", 5000, false), reps: number("reps", 100_000), isPounds: c.isPounds === true,
    ...(exercises.length ? { exercises } : {}),
  };
}

export function parseDraft(body: Record<string, unknown>): Draft {
  const { scope, photos = [] } = body;
  if (!["public", "friends", "only", "except", "self"].includes(scope as string)) throw bad("scope 不对");
  if (!Array.isArray(photos)) throw bad("photos 不对");
  if (photos.length > MAX_PHOTOS) throw new HttpError(400, "too_many_photos");
  return {
    text: parseText(body.text ?? "", 500), card: parseCard(body.card), scope: scope as Scope, people: parseIDs(body.people), mentions: parseIDs(body.mentions),
    photos: (photos as Record<string, unknown>[]).map((p) => ({ sha: parseSha(p?.sha), thumb: parseSha(p?.thumb), w: parseNumber(p?.w, 1, 20_000), h: parseNumber(p?.h, 1, 20_000) })),
    at: body.at === undefined || body.at === null ? undefined : parseNumber(body.at, 0, Number.MAX_SAFE_INTEGER), delay: body.delay === undefined || body.delay === null ? 0 : parseNumber(body.delay, 0, 3600),
  };
}

export function parseReport(body: Record<string, unknown>): Report {
  const [post, comment, person] = ["post", "comment", "person"].map((key) => optionalString(body, key, 36));
  if ([post, comment, person].filter(Boolean).length !== 1) throw bad("只能举报一样");
  if (!["spam", "abuse", "sexual", "violence", "other"].includes(body.reason as string)) throw bad("reason 不对");
  return { post, comment, person, reason: body.reason as string, text: parseText(body.text ?? "", 300) };
}

export function parsePage(query: URLSearchParams, usual: number): Page {
  const read = (key: string, otherwise: number, max: number) => query.has(key) ? parseNumber(Number(query.get(key) || NaN), 1, max) : otherwise;
  return { before: read("before", Number.MAX_SAFE_INTEGER, Number.MAX_SAFE_INTEGER), limit: read("limit", usual, 50) };
}
export const parseTime = (value: unknown) => parseNumber(value, 0, Number.MAX_SAFE_INTEGER);
