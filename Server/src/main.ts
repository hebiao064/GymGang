import { existsSync } from "node:fs";
import { createApp } from "./app.ts";
import { loadConfig } from "./config.ts";

if (existsSync(".env")) process.loadEnvFile(".env");
const config = loadConfig(), app = createApp(config);

const maintain = () => app.maintain().catch((error: unknown) => console.error(error));
await app.sync.cleanFiles();
void maintain();
const timer = setInterval(maintain, 3_600_000);

app.server.listen(config.port, config.host, () => {
  console.log(`已启动 http://${config.host}:${config.port}，数据目录 ${config.dataDir}`);
  if (config.devLogin) console.log("开发登录已打开，不验证身份，只能用于本机调试");
  if (!config.appleAudiences.length && !config.googleAudiences.length) console.log("还没有配置 APPLE_AUDIENCES / GOOGLE_AUDIENCES，真实登录会被拒绝");
  if (!config.contact) console.log("还没有配置 CONTACT，隐私政策、用户协议和 /support 上不会显示联系方式");
  if (config.appleAudiences.length && !config.apple) console.log("还没有配置 Apple 密钥，注销账号时无法撤销 Apple 授权，上架前必须补上");
});

for (const signal of ["SIGINT", "SIGTERM"] as const) process.once(signal, () => { clearInterval(timer); void app.close().then(() => process.exit(0)); });
