import { readFileSync, statSync } from "node:fs";
import { join } from "node:path";

/** 只收明显违规、不容易误伤的。更多的写进数据目录里的 blocked-words.txt，一行一个，# 开头的是说明 */
const BUILT_IN = [
  "约炮", "裸聊", "援交", "招嫖", "卖淫", "色情网站", "成人影片", "儿童色情", "网络赌博", "赌博平台", "博彩平台", "六合彩", "代开发票", "出售枪支", "冰毒", "海洛因",
  "傻逼", "傻屄", "操你妈", "草你妈", "肏你", "狗杂种", "死全家",
  "nigger", "nigga", "faggot", "kike", "cunt", "whore", "kill yourself", "child porn", "porn", "pornhub", "sex cam", "escort service", "online casino", "buy steroids",
];
const FILE = "blocked-words.txt";
const SEPARATOR = String.raw`[\s\p{P}\p{S}\p{Cf}]*`;

/** 全角变半角、大写变小写 */
const normalize = (text: string) => text.normalize("NFKC").toLowerCase();

/** 字之间插了空格或符号也算；英文词前后不能连着别的字母，免得误伤 class 这样的词 */
function pattern(word: string): string {
  const letters = [...normalize(word).replace(/[\s\p{P}\p{S}\p{Cf}]/gu, "")];
  if (!letters.length) return "";
  const isLatin = (c: string) => /[a-z0-9]/.test(c);
  return (isLatin(letters[0]!) ? "(?<![a-z0-9])" : "") + letters.join(SEPARATOR) + (isLatin(letters.at(-1)!) ? "(?![a-z0-9])" : "");
}

/** 公开内容里不能出现的词。改了文件不用重启 */
export class WordFilter {
  private path: string;
  private loadedAt = -1;
  private words = /(?!)/u;
  constructor(dataDir: string) { this.path = join(dataDir, FILE); }

  blocks(...texts: string[]): boolean {
    const changedAt = statSync(this.path, { throwIfNoEntry: false })?.mtimeMs ?? 0;
    if (changedAt !== this.loadedAt) {
      const added = changedAt ? readFileSync(this.path, "utf8").split("\n").filter((line) => !line.trim().startsWith("#")) : [];
      this.words = new RegExp([...BUILT_IN, ...added].map(pattern).filter(Boolean).join("|"), "u");
      this.loadedAt = changedAt;
    }
    return texts.some((text) => this.words.test(normalize(text)));
  }
}
