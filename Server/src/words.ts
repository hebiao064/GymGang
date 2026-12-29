// 看和改自带的屏蔽词表（words.dat）。格式写在词表开头
//   node src/words.ts > 文件     解出来
//   node src/words.ts 文件       改好的存回去，再跑 npm test
import { readFileSync, writeFileSync } from "node:fs";
import { encodeWords, readWords, WORDS_FILE } from "./filter.ts";

const from = process.argv[2];
if (from) writeFileSync(WORDS_FILE, encodeWords(readFileSync(from, "utf8"))); else process.stdout.write(readWords());
