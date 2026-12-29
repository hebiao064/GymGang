import assert from "node:assert/strict";
import { appendFileSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { after, test } from "node:test";
import { type Kind, readWords, WordFilter } from "../src/filter.ts";

const folder = mkdtempSync(join(tmpdir(), "gymgang-")), filter = new WordFilter(folder);
after(() => rmSync(folder, { recursive: true }));

/** 词表里普通的词，按分类。坏词不写在这里，直接从词表里拿 */
const words = new Map<string, string[]>();
let group: string[] = [];
for (const line of readWords().split("\n").map((l) => l.trim()).filter((l) => l && !l.startsWith("#"))) {
  const name = /^\[(\w+)\]$/.exec(line)?.[1];
  if (name) words.set(name, group = []); else if (!line.startsWith("~")) group.push(line);
}
const kinds = [...words.keys()].filter((k) => k !== "allow") as Kind[];

test("词表里的每个词都拦得住：大写、全角、隔开写也一样", () => {
  assert.deepEqual([...kinds].sort(), ["abuse", "ads", "hate", "illegal", "sexual", "threat"]);
  for (const kind of kinds) for (const word of words.get(kind)!) {
    const wide = word.replace(/[!-~]/g, (c) => String.fromCharCode(c.charCodeAt(0) + 0xfee0)), apart = [...word.replaceAll(" ", "")];
    for (const text of [word, `今天${word}。`, word.toUpperCase(), wide, apart.join("*"), apart.join(" \u200b")]) assert.ok(filter.find("public", "好的", text), `${kind} ${text}`);
  }
});

test("骂人和广告只在谁都看得到的地方管，其余的朋友之间也不行", () => {
  for (const kind of kinds) for (const word of words.get(kind)!) assert.equal(filter.find("friends", word) !== undefined, filter.find("public", word) !== "abuse" && filter.find("public", word) !== "ads", word);
  for (const [text, kind] of [["网络 赌博", "illegal"], ["Steroids for sale!", "illegal"], ["微信：coach_lee88", "ads"], ["138-1234-5678", "ads"], ["t.me/xyz", "ads"]] as const) assert.equal(filter.find("public", text), kind, text);
  assert.throws(() => filter.check("public", "加微信 abc12345 领取食谱"), { status: 422, code: "blocked_words", kind: "ads", message: "里面像是广告或联系方式" });
  filter.check("friends", "加微信 abc12345 领取食谱");
});

test("健身常说的话不误伤", () => {
  const fine = `硬拉 180 公斤|干拉三组|练翘臀|杀招是臀推|直腿硬拉|罗马尼亚硬拉|snatch 60kg|clean and jerk PR|jerk off the rack 100kg|Push jerk|今天卧推爆乳酸了|姜黄片和鱼油|蛋黄片|每天做 爱上运动|每天做，爱上训练|做爱心早餐
    |路口交叉那家健身房|在十字路口交班|支援交通|一次性交一年会费|人群交流|在群交作业|早操逼近极限|别傻傻逼自己|买了一支那种笔|百家乐福|体操你妈妈会做吗|饼干你妈也爱吃|聊以自慰|this leg day will kill you|my trainer will kill me|I got a white power rack
    |good to go, ok?|class assessment|Scunthorpe popcorn|spic and span|food porn|cream pie after training|ass to grass squats|glute bridge|butt day|dick's gym|retarding force|今日入场 500 人|每日入 2000 大卡|加个微信一起练|微信步数 12000|发到微信朋友圈了
    |135 10 145 8 155 6|1RM 135kg 100 80|5x5 3x10 8x12|练到残废|虐腿虐到哭|这组杀了你的腿|练胸杀死比赛|叫鸡胸肉外卖|维生素A片|BCAA片|美女优先|骚操作|放射状疼痛|乳清蛋白|巨乳清桶|盆底肌训练|裸重 80kg|裸足|炸胸|超级组
    |SB 侧弯|hang snatch|hang the whites plate|gonna kill this set|suck in your belly|cock your wrist|cocky|analysis|therapist|Essex|cumulative|bitch of a workout|fuck yeah|use code|私教课上完了|兼职健身教练|领取会员卡|优惠到期|snatch|clean and jerk|卧推|第 3 周`.split("|").map((t) => t.trim());
  for (const text of fine) assert.equal(filter.find("public", text), undefined, text);
});

test("App 自己的文字、动作名和说明都发得出去", () => {
  const root = join(import.meta.dirname, "../.."), files = ["GymGang", "Shared", "GymGangWatch"].flatMap((dir) => readdirSync(join(root, dir), { recursive: true, encoding: "utf8" }).filter((name) => /\.(swift|strings)$/.test(name)).map((name) => join(root, dir, name)));
  const texts = files.flatMap((path) => [...readFileSync(path, "utf8").matchAll(/"((?:[^"\\\n]|\\.)*)"/g)].map((m) => m[1]!));
  assert.ok(texts.length > 5000, "没有找到 App 的文字");
  assert.deepEqual(texts.filter((text) => filter.find("public", text)), []);
});

test("自己加的词和放行的词写在数据目录里，马上生效", () => {
  assert.equal(filter.find("friends", "减肥药"), undefined);
  appendFileSync(join(folder, "blocked-words.txt"), "# 说明\n\n减肥药\n~(\n");
  assert.equal(filter.find("friends", "好用的", "减 肥 药"), "other");
  assert.equal(filter.find("friends", "说明"), undefined);
  writeFileSync(join(folder, "allowed-words.txt"), "赌博平台\n");
  assert.equal(filter.find("public", "远离赌博平台"), undefined);
  assert.equal(filter.find("public", "网络赌博"), "illegal");
});
