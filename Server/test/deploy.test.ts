import assert from "node:assert/strict";
import { execFile } from "node:child_process";
import { chmodSync, existsSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { after, before, test } from "node:test";
import { parseEnv } from "node:util";
import { loadConfig } from "../src/config.ts";
import { startApp, startIssuer } from "./helpers.ts";

// 只在临时目录里跑：setup.sh 只写配置，azure.sh 用假的 az 和 curl，不会碰到真的服务器
const deploy = join(import.meta.dirname, "../deploy"), APPLE = "com.hebiao.gymgang";
let folder: string, issuer: Awaited<ReturnType<typeof startIssuer>>;
before(async () => { folder = mkdtempSync(join(tmpdir(), "gymgang-deploy-")); issuer = await startIssuer(); });
after(() => { issuer.close(); rmSync(folder, { recursive: true }); });

function run(file: string, args: string[], env: Record<string, string>): Promise<{ code: number; output: string }> {
  return new Promise((done) => execFile("/bin/bash", [file, ...args], { env: { PATH: "/usr/bin:/bin", ...env } }, (error, stdout, stderr) => done({ code: error ? 1 : 0, output: stdout + stderr })));
}
/** 在 old 的基础上更新，返回写好的配置；没写成就是原来的内容 */
async function setup(values: Record<string, string>, old?: string) {
  const file = join(mkdtempSync(join(folder, "env-")), "gymgang.env");
  if (old !== undefined) writeFileSync(file, old);
  const result = await run(join(deploy, "setup.sh"), [], { DOMAIN: "example.com", ONLY_CONFIG: "1", ENV_FILE: file, ...values });
  return { ...result, text: existsSync(file) ? readFileSync(file, "utf8") : undefined };
}

test("照文档安装后，Apple 账号能登录、再登录还是同一个账号，记录取得回来", async () => {
  const { code, text } = await setup({ APPLE, GOOGLE: "g-client", CONTACT: "mail@example.com" });
  assert.equal(code, 0);
  const { appleAudiences, googleAudiences, contact, devLogin } = loadConfig(parseEnv(text!) as NodeJS.ProcessEnv);
  assert.deepEqual([appleAudiences, googleAudiences, contact, devLogin], [[APPLE], ["g-client"], "mail@example.com", false]);
  const s = await startApp({ appleAudiences, googleAudiences, devLogin }, issuer);
  const login = async (claims = {}) => {
    const { nonce } = (await s.call("POST", "/v1/auth/challenge", { body: {} })).body;
    return s.call("POST", "/v1/auth/apple", { body: { token: issuer.token({ nonce, sub: "deploy", ...claims }), nonce } });
  };
  const first = await login();
  assert.equal(first.status, 200);
  const pushed = await s.push(first.body.token, { id: "1", body: "{}", blobs: [] });
  assert.equal(pushed.status, 200);
  const again = await login();
  assert.equal(again.body.user.id, first.body.user.id);
  assert.deepEqual((await s.pull(again.body.token)).body.records.map((r: { id: string }) => r.id), ["1"]);
  assert.equal((await login({ aud: "com.other.app" })).status, 401, "别的 App 照样不行");
  await s.close();
});

test("更新时漏填的沿用原来的，自己加的几行照留；填 - 才去掉", async () => {
  const old = `NODE_ENV=production\nPORT=1\nGOOGLE_AUDIENCES=g-old\nAPPLE_AUDIENCES=${APPLE}\nCONTACT=旧的 联系方式\nAPPLE_TEAM_ID=T\nMAX_USER_MB=5\n`;
  const values = async (env: Record<string, string>) => {
    const { code, output, text } = await setup(env, old);
    assert.equal(code, 0, output);
    return parseEnv(text!);
  };
  let kept = await values({});
  assert.deepEqual([kept.GOOGLE_AUDIENCES, kept.APPLE_AUDIENCES, kept.CONTACT, kept.PORT, kept.APPLE_TEAM_ID, kept.MAX_USER_MB], ["g-old", APPLE, "旧的 联系方式", "8787", "T", "5"]);
  kept = await values({ GOOGLE: "g-new", CONTACT: "-" });
  assert.deepEqual([kept.GOOGLE_AUDIENCES, kept.APPLE_AUDIENCES, kept.CONTACT], ["g-new", APPLE, ""]);
  kept = await values({ APPLE: "-" });
  assert.deepEqual([kept.GOOGLE_AUDIENCES, kept.APPLE_AUDIENCES], ["g-old", ""]);
});

test("会让人登录不了的，动手之前就停下，原来的配置不变", async () => {
  const cases: [string, Record<string, string>, string | undefined][] = [
    ["头一次安装没填 Apple", { GOOGLE: "g" }, undefined], ["什么都没填", {}, undefined], ["原来就没有 Apple", { GOOGLE: "g" }, "GOOGLE_AUDIENCES=g\nAPPLE_AUDIENCES=\n"],
    ["两种都不要", { APPLE: "-", GOOGLE: "-" }, `GOOGLE_AUDIENCES=g\nAPPLE_AUDIENCES=${APPLE}\n`], ["只剩的一种也不要了", { APPLE: "-" }, `GOOGLE_AUDIENCES=\nAPPLE_AUDIENCES=${APPLE}\n`],
  ];
  for (const [name, env, old] of cases) {
    const { code, output, text } = await setup(env, old);
    assert.deepEqual([code, text], [1, old], name);
    assert.match(output, /什么都没有改/, name);
  }
});

test("azure.sh：头一次安装缺了 Apple 就不创建任何东西；更新时交给服务器上的配置", async () => {
  const bin = mkdtempSync(join(folder, "bin-")), log = join(bin, "log"), sent = join(bin, "sent.sh");
  writeFileSync(join(bin, "az"), `#!/bin/bash
echo "$*" >> "${log}"
case "$*" in
  "account show"*|"storage account show"*|"vm show"*identity*) echo id ;;
  "vm show"*) [ -n "$HAS_VM" ] ;;
  "vm run-command"*) for a in "$@"; do case "$a" in @*) cp "\${a#@}" "${sent}" ;; esac; done; echo 安装完成 ;;
esac
`);
  writeFileSync(join(bin, "curl"), "#!/bin/bash\necho ok\n");
  writeFileSync(join(bin, "ssh-keygen"), "#!/bin/bash\n");
  for (const name of ["az", "curl", "ssh-keygen"]) chmodSync(join(bin, name), 0o755);
  const azure = async (args: string[], hasVM: boolean) => {
    for (const file of [log, sent]) rmSync(file, { force: true });
    const { code } = await run(join(deploy, "azure.sh"), args, { PATH: `${bin}:/usr/bin:/bin`, HAS_VM: hasVM ? "1" : "" });
    return { code, creates: /create|update|run-command/.test(readFileSync(log, "utf8")), script: existsSync(sent) ? readFileSync(sent, "utf8") : "" };
  };
  for (const args of [["test"], ["test", "g", "mail"], ["test", "", "mail", "westus2", "-"], ["test", "-", "mail", "westus2", "-"]]) {
    assert.deepEqual(await azure(args, false), { code: 1, creates: false, script: "" }, args.join(" "));
  }
  const first = await azure(["test", "g", "mail", "westus2", APPLE], false);
  assert.deepEqual([first.code, first.creates], [0, true]);
  assert.match(first.script, new RegExp(`^APPLE=${APPLE}$`, "m"));
  assert.match(first.script, /^DOMAIN=test\.westus2\.cloudapp\.azure\.com$/m);
  assert.equal((await azure(["test", "g", "mail", "westus2", "-"], false)).code, 0, "只用 Google");
  assert.match((await azure(["test"], true)).script, /^APPLE=''$/m);
});
