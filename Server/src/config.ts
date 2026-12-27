import { readFileSync } from "node:fs";

export type Apple = { teamID: string; keyID: string; privateKey: string };

export type Config = {
  host: string;
  port: number;
  dataDir: string;
  /** 允许登录的 App：Apple 填 Bundle ID，Google 填 iOS 客户端 ID */
  appleAudiences: string[];
  googleAudiences: string[];
  /** 用来换取和撤销 Apple 授权，注销账号时必须有 */
  apple?: Apple;
  devLogin: boolean;
  trustProxy: boolean;
  /** 隐私政策页上的联系方式：邮箱或网址 */
  contact: string;
  /** 每个用户的云端空间上限 */
  maxUserBytes: number;
  endpoints: { appleKeys: string; googleKeys: string; appleToken: string; appleRevoke: string };
};

export const defaultEndpoints = {
  appleKeys: "https://appleid.apple.com/auth/keys",
  googleKeys: "https://www.googleapis.com/oauth2/v3/certs",
  appleToken: "https://appleid.apple.com/auth/token",
  appleRevoke: "https://appleid.apple.com/auth/revoke",
};

export function loadConfig(env: NodeJS.ProcessEnv = process.env): Config {
  const list = (value?: string) => (value ?? "").split(",").map((s) => s.trim()).filter(Boolean);
  const host = env.HOST ?? "127.0.0.1";
  const devLogin = env.DEV_LOGIN === "1";
  // 开发登录不验证身份，只允许本机访问
  if (devLogin && (env.NODE_ENV === "production" || !["127.0.0.1", "::1", "localhost"].includes(host))) {
    throw new Error("DEV_LOGIN 只能在本机调试时打开：去掉 DEV_LOGIN，或把 HOST 设为 127.0.0.1");
  }
  // 有反向代理就说明对外提供服务
  if (devLogin && env.TRUST_PROXY === "1") throw new Error("DEV_LOGIN 不能和 TRUST_PROXY 一起用：对外提供服务时请去掉 DEV_LOGIN");
  const privateKey = env.APPLE_PRIVATE_KEY_FILE ? readFileSync(env.APPLE_PRIVATE_KEY_FILE, "utf8") : env.APPLE_PRIVATE_KEY?.replaceAll("\\n", "\n");
  const parts = [env.APPLE_TEAM_ID, env.APPLE_KEY_ID, privateKey];
  if (parts.some(Boolean) && !parts.every(Boolean)) throw new Error("APPLE_TEAM_ID、APPLE_KEY_ID、APPLE_PRIVATE_KEY(_FILE) 要么都填，要么都不填");
  const config: Config = {
    host, devLogin,
    port: Number(env.PORT ?? 8787),
    dataDir: env.DATA_DIR ?? "./data",
    appleAudiences: list(env.APPLE_AUDIENCES),
    googleAudiences: list(env.GOOGLE_AUDIENCES),
    trustProxy: env.TRUST_PROXY === "1",
    contact: env.CONTACT ?? "",
    maxUserBytes: Number(env.MAX_USER_MB ?? 1024) * 1024 * 1024,
    endpoints: defaultEndpoints,
  };
  if (privateKey) config.apple = { teamID: env.APPLE_TEAM_ID!, keyID: env.APPLE_KEY_ID!, privateKey };
  return config;
}
