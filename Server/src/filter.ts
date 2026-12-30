import { readFileSync, statSync } from "node:fs";
import { join } from "node:path";
import { gunzipSync, gzipSync } from "node:zlib";
import { HttpError } from "./http.ts";

/** 自带的词表。代码仓库是公开的，存成编码过的，免得照着绕。看和改都用 words.ts */
const BUILT_IN = join(import.meta.dirname, "words.dat");
export const readWords = (): string => gunzipSync(Buffer.from(readFileSync(BUILT_IN, "utf8"), "base64")).toString("utf8");
export const encodeWords = (text: string): string => `${gzipSync(text, { level: 9 }).toString("base64").replace(/.{1,100}/g, "$&\n")}`;
export const WORDS_FILE = BUILT_IN;

/** 服务器上自己加的，在数据目录里，一行一个，# 开头的是说明。改了不用重启 */
export const ADDED = { block: "blocked-words.txt", allow: "allowed-words.txt" } as const;

/** 为什么不能发。other 是自己加的词 */
export type Kind = "sexual" | "hate" | "threat" | "illegal" | "abuse" | "ads" | "other";
const MESSAGES: Record<Kind, string> = {
  sexual: "里面有色情内容", hate: "里面有歧视或仇恨的话", threat: "里面有威胁别人的话", illegal: "里面像是在说赌博或违禁品买卖",
  abuse: "里面有骂人的话", ads: "里面像是广告或联系方式", other: "里面有不能发的词",
};
/** 朋友之间开玩笑、约着练不该被拦，这两类只在谁都看得到的地方管 */
const PUBLIC_ONLY: Kind[] = ["abuse", "ads"];
/** 谁看得到：所有人（广场和它下面的评论、名字），还是只有朋友 */
export type Place = "public" | "friends";

// 两个字的词中间只跳过空格和符号：「每天做，爱上运动」中间是停顿，不是故意隔开。长的词标点也跳过
const NEAR = String.raw`(?:[^\S\n]|[\p{S}*._\-~·•/\\|"'])*`, FAR = String.raw`[\s\p{P}\p{S}]*`;
/** 挡住放行的词用的，不会和任何词连起来 */
const MASK = "\ue000";
const isLatin = (c: string) => /[a-z0-9]/.test(c);
/** 一对一对写：前一个换成后一个 */
const pairs = (text: string) => new Map([...text].flatMap((c, i, all) => i % 2 ? [] : [[c, all[i + 1]!] as const]));
/** 词表里用得到的繁体字 */
const TRADITIONAL = pairs("約约賭赌網网絡络臺台聯联電电報报賣卖雞鸡強强發发領领優优諮咨詢询課课職职賺赚錢钱貸贷無无碼码媽妈給给愛爱殺杀黃黄貨货線线號号樓楼鳳凤圍围視视頻频戀恋姦奸輪轮穢秽蕩荡亂乱婦妇騷骚絲丝襪袜內内藥药艷艳豔艳賤贱滾滚時时槍枪類类現现購购掃扫進进辦办證证薦荐韓韩國国猶犹還还儲储傢家親亲兒儿");
/** 长得和英文字母一样的西里尔字母 */
const LOOKALIKES = pairs("аaеeоoрpсcхxуyіiѕsјjкkмmтtвbнh");
const LEET: Record<string, string> = { "0": "o", "1": "i", "3": "e", "4": "a", "5": "s", "7": "t", "@": "a", $: "s" };

/** 全角变半角、大写变小写、繁体变简体，去掉看不见的字符和字母上的附加符号 */
function normalize(text: string): string {
  return [...text.normalize("NFKD").toLowerCase().replace(/[\p{Mn}\p{Cf}]/gu, "").replace(/[‘’`]/g, "'")].map((c) => TRADITIONAL.get(c) ?? LOOKALIKES.get(c) ?? c).join("");
}
/** p0rn 这样夹着数字的。只有数字和单位的不变 */
const unleet = (text: string) => text.replace(/[a-z0-9@$]+/g, (word) => /[a-z]/.test(word) ? word.replace(/[^a-z]/g, (c) => LEET[c] ?? c) : word);

const quote = (c: string) => c.replace(/[\\^$.*+?()[\]{}|/-]/g, String.raw`\$&`);
/** 一个词写成正则。字之间插了空格或符号也算；英文要么连着，要么每个字母都隔开，前后不能连着别的字母，免得误伤 class、go ok 这样的 */
function pattern(word: string): string {
  const text = normalize(word), parts = text.match(/[a-z0-9]+|[^\sa-z0-9\p{P}\p{S}]/gu);
  if (!parts) return "";
  const gap = parts.join("").length === 2 ? NEAR : FAR;
  const body = parts.map((p) => isLatin(p) && p.length > 1 ? `(?:${p}|${[...p].join(NEAR.replace(/\*$/, "+"))})` : quote(p)).join(gap);
  const first = parts[0]!, last = parts.at(-1)!;
  return (isLatin(first) ? "(?<![a-z0-9])" : "") + body + (isLatin(last) ? `${last.length > 3 ? "(?:e?s)?" : ""}(?![a-z0-9])` : "");
}
const lines = (text: string) => text.split("\n").map((l) => l.trim()).filter((l) => l && !l.startsWith("#"));
const anyOf = (patterns: string[], flags = "u") => new RegExp(patterns.filter(Boolean).join("|") || "(?!)", flags);

type Rules = { kind: Kind; all: RegExp; latin: RegExp }[];
const isLatinWord = (line: string) => !line.startsWith("~") && /^[a-z0-9 ]+$/.test(normalize(line));

/** 分类写在 [ ] 里，~ 开头的是正则，里面的空格表示中间可以插空格或符号 */
function parse(text: string): Map<string, string[]> {
  const groups = new Map<string, string[]>();
  let group: string[] = [];
  for (const line of lines(text)) {
    const name = /^\[(\w+)\]$/.exec(line)?.[1];
    if (name) groups.set(name, group = groups.get(name) ?? []); else group.push(line);
  }
  return groups;
}
const compile = (line: string) => line.startsWith("~") ? line.slice(1).replaceAll(" ", NEAR) : pattern(line);

/** 别人看得到的文字，发布前先查一遍 */
export class WordFilter {
  private paths: string[];
  private builtIn = parse(readWords());
  private loadedAt = "";
  private rules: Rules = [];
  private allowed = /(?!)/gu;
  constructor(dataDir: string) { this.paths = [ADDED.block, ADDED.allow].map((name) => join(dataDir, name)); }

  private load(): void {
    const changedAt = this.paths.map((path) => statSync(path, { throwIfNoEntry: false })?.mtimeMs ?? 0);
    if (changedAt.join() === this.loadedAt) return;
    // 自己加的一律当成普通的词，写错了也不会让服务器出错
    const [block, allow] = this.paths.map((path, i) => changedAt[i] ? lines(readFileSync(path, "utf8")).map((l) => l.replace(/^~+/, "")) : []) as [string[], string[]];
    const groups = [...this.builtIn].filter(([name]) => name !== "allow");
    this.rules = [...groups, ["other", block] as const].map(([kind, words]) => ({ kind: kind as Kind, all: anyOf(words.map(compile)), latin: anyOf(words.filter(isLatinWord).map(pattern)) }));
    this.allowed = anyOf([...this.builtIn.get("allow") ?? [], ...allow].map(pattern).sort((a, b) => b.length - a.length), "gu");
    this.loadedAt = changedAt.join();
  }

  /** 哪里不能发。能发就是 undefined */
  find(place: Place, ...texts: string[]): Kind | undefined {
    this.load();
    const clean = texts.filter(Boolean).map((text) => normalize(text).replace(this.allowed, MASK)), latin = clean.map(unleet);
    const has = (rule: RegExp, all: string[]) => all.some((text) => rule.test(text));
    return this.rules.find(({ kind, all, latin: words }) => (place === "public" || !PUBLIC_ONLY.includes(kind)) && (has(all, clean) || has(words, latin)))?.kind;
  }

  /** 不能发就报错。code 旧版 App 也认得，kind 让新版说得更清楚 */
  check(place: Place, ...texts: string[]): void {
    const kind = this.find(place, ...texts);
    if (kind) throw new HttpError(422, "blocked_words", MESSAGES[kind], kind);
  }
}
