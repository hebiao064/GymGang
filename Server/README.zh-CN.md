# 账号与同步服务器

[English](README.md) | 简体中文

负责 Apple / Google 登录、云端备份和多设备同步。用 Node 24.2 以上版本直接运行，不需要安装依赖；数据存在一个 SQLite 文件和图片文件夹里。

## 在本机试用

```sh
cd Server
npm run dev        # http://localhost:8787，带免验证的「开发登录」
```

然后在 Xcode 里运行 App（调试版默认连本机），打开「我的 → 账号与同步 → 开发登录」。

## 上线

1. **Apple**：在 developer.apple.com 给 App ID 打开 Sign in with Apple；在 Keys 里新建一个勾选它的密钥，下载 `.p8`。
2. **Google**（可选）：在 Google Cloud Console 建一个 iOS 类型的 OAuth 客户端，填 App 的 Bundle ID。
3. 把 `.env.example` 复制成 `.env`，按注释填好。
4. 准备一台云主机和域名，运行 `npm start`，或者用 Docker：
   ```sh
   docker build -t gymgang-server .
   docker run -d --restart unless-stopped --env-file .env -v gymgang-data:/data -v /路径/AuthKey.p8:/key.p8:ro \
     -e DATA_DIR=/data -e APPLE_PRIVATE_KEY_FILE=/key.p8 -p 127.0.0.1:8787:8787 gymgang-server
   ```
5. 前面放一个提供 HTTPS 的反向代理，并设 `TRUST_PROXY=1`。用 Caddy 只要两行：
   ```
   api.example.com {
     reverse_proxy 127.0.0.1:8787
   }
   ```
6. 在 `Config/local.json` 填 `server`（如 `https://api.example.com`）和 `googleClientID`，运行 `python3 Config/generate_project.py`，重新编译 App。

服务器自带隐私政策和用户协议页面（`/privacy`、`/terms`），App 会链接过去。请按你的实际情况修改 `src/pages.ts` 里的内容。

服务器只能跑一个进程，不要开多个实例共用一个数据目录。

升级时请沿用原来的数据目录或 Docker 卷。服务器会按原文件名打开已有数据库。新安装使用 `gymgang.db`。

### 一键部署到 Azure

```sh
az login
Server/deploy/azure.sh 名称 Google客户端ID 联系方式
```

会创建一台 Ubuntu 服务器（2 核、4 GB 内存、64 GB 硬盘）和一个备份存储，装好 Node、Caddy 和 HTTPS 证书，网址是 `https://名称.westus2.cloudapp.azure.com`。按 2026 年 12 月的标价每月约 40 美元，想便宜些可以在前面加 `SIZE=Standard_B2ats_v2 DISK_GB=32 DISK_SKU=StandardSSD_LRS STORE_SKU=Standard_LRS`，约 13 美元。

- 服务器装的是 GitHub 上 `main` 分支的代码。推送后用同样的参数再运行一次就是更新，漏填的参数会被清空。
- 只开放 80 和 443 端口，没有 SSH，维护用 `az vm run-command`。
- 每天备份一次，同步到备份存储，另一个地区还有一份。备份留 21 天，删掉后 7 天内还能找回。
- 全部删除：`az group delete -n gymgang`，**备份也会一起删掉**。

其他云的 Ubuntu 24.04 主机可以直接用 root 运行 `DOMAIN=域名 GOOGLE=客户端ID deploy/setup.sh`，但要自己把 `/var/backups/gymgang` 同步到别处。

### `.env` 里的设置

| 名称 | 作用 |
|---|---|
| `APPLE_AUDIENCES` | 允许登录的 App 的 Bundle ID，必须和 App 完全一致 |
| `GOOGLE_AUDIENCES` | Google Cloud 里的 iOS 客户端 ID，不用 Google 登录就留空 |
| `APPLE_TEAM_ID`、`APPLE_KEY_ID`、`APPLE_PRIVATE_KEY_FILE` | 用户注销账号时撤销 Apple 授权用，上架必填 |
| `DATA_DIR` | 数据目录，要放在会备份的磁盘上 |
| `TRUST_PROXY` | 前面有 Caddy、Nginx 这类反向代理时填 `1`，否则留空 |
| `CONTACT` | 隐私政策页上显示的联系方式，邮箱或网址 |
| `MAX_USER_MB` | 每个用户的空间上限（MB） |
| `BACKUP_DAYS` | 备份保留多少天，默认 30 |

不要把 `.env` 和 `.p8` 私钥提交到代码仓库。

## 备份

```sh
npm run backup -- /另一块磁盘/备份
```

运行时也能执行。每次在 `db` 里多存一份数据库；图片在 `blobs` 里只存一份，备份和数据在同一块磁盘时不多占空间。超过 `BACKUP_DAYS` 天的数据库会删掉，剩下的数据库都用不到的图片也一起删。

建议每天定时跑，并把整个文件夹同步到别的机器。用户数据只有这一份，丢了只能靠每个人手机上的那份补回来。

恢复时先停掉服务器，从 `db` 里挑一份复制到空的数据目录，改名为 `gymgang.db`，再把 `blobs` 复制到旁边，然后启动。那份数据库用不到的图片会在启动时清掉。每份备份都带新的编号，各台手机下次同步时会发现云端恢复过，自动把备份之后的内容补传上来，不会用旧内容盖掉手机上的。

## 数据规则

- 内容以明文存在服务器上，**能登录服务器的人都能看到**。请限制访问，并给磁盘加密。
- 进度照片、经期、学员资料要用户自己打开才上传；关闭后云端立即删除。
- App 不上传从「Apple 健康」读来的训练、体重，也不上传心率和热量。
- 语音记组的录音不经过服务器：由苹果的语音识别处理，手机支持时在本机完成。用户选了由 Claude 或 GPT 听懂时，App 用用户自己的 key 直接请求 Anthropic 或 OpenAI，文字和 key 都不经过这台服务器。
- 正在进行的训练大约每分钟备份一次，存成单独的草稿，练完或放弃后删除。
- 注销会立即删除全部数据，Apple 授权随后在后台撤销，失败会每小时重试；备份里的旧数据要等过期才删，所以 `BACKUP_DAYS` 不要超过你承诺的期限（自带的隐私政策写的是 30 天）。同步到别处的副本如果留得更久，也要算进去。
- 日志只记请求路径、状态码和耗时。

## 接口

除登录外都要带 `Authorization: Bearer 令牌`。出错时返回 `{"error":{"code":"…"}}`。

| 接口 | 作用 |
|---|---|
| `POST /v1/auth/challenge` | 取一次性随机数，写进身份令牌的 nonce |
| `POST /v1/auth/apple`、`/google` | 用身份令牌登录，返回会话令牌 |
| `GET /v1/me`、`DELETE /v1/me` | 账号信息、注销 |
| `POST`、`DELETE /v1/me/identities/{apple,google}` | 绑定、解绑登录方式 |
| `PUT /v1/me/optional` | 同意上传哪些敏感分类 |
| `POST /v1/signout` | 退出，`everywhere` 为真时退出所有设备 |
| `GET /v1/sync?since=游标`、`POST /v1/sync` | 拉取和写入记录，规则见 `src/sync.ts` |
| `PUT /v1/blobs/{sha256}?kind=分类`、`GET /v1/blobs/{sha256}`、`POST /v1/blobs/missing` | 图片 |

## 测试

```sh
npm install && npm run check && npm test
```

App 端的同步测试也可以对着真实服务器跑：先 `npm run dev`，再给测试进程设环境变量 `TEST_RUNNER_GYMGANG_SERVER=http://localhost:8787`，运行 `SyncTests`。
