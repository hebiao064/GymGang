# 账号、同步和朋友圈服务器

[English](README.md) | 简体中文

负责 Apple / Google 登录、云端备份、多设备同步和朋友圈。用 Node 24.2 以上版本直接运行，不需要安装依赖；数据存在一个 SQLite 文件和图片文件夹里。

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

服务器自带隐私政策、用户协议和技术支持页面（`/privacy`、`/terms`、`/support`），App 会链接过去。请按你的实际情况修改 `src/pages.ts` 里的内容。分享出去的训练（`/w/…`）和加朋友的邀请（`/u/…`）也是这里的网页，不用登录就能看，所以域名要让朋友也能打开。

广场是公开的，任何登录的人都能发，上线前请看下面的「管理朋友圈」，并填好 `CONTACT`。

服务器只能跑一个进程，不要开多个实例共用一个数据目录。

升级时请沿用原来的数据目录或 Docker 卷。服务器会按原文件名打开已有数据库。新安装使用 `gymgang.db`。

### 一键部署到 Azure

```sh
az login
Server/deploy/azure.sh 名称 Google客户端ID 联系方式 westus2 App的BundleID
```

会创建一台 Ubuntu 服务器（2 核、4 GB 内存、64 GB 硬盘）和一个备份存储，装好 Node、Caddy 和 HTTPS 证书，网址是 `https://名称.westus2.cloudapp.azure.com`。按 2026 年 12 月的标价每月约 40 美元，想便宜些可以在前面加 `SIZE=Standard_B2ats_v2 DISK_GB=32 DISK_SKU=StandardSSD_LRS STORE_SKU=Standard_LRS`，约 13 美元。

- 最后一个参数是 App 的 Bundle ID，和正式版一样，例如 `com.example.app`。填错或不填，Apple 登录会一律失败，所以头一次安装时不填会直接停下。只用 Google 登录就填 `-`，并在 App 里去掉 Apple 登录的按钮。
- 服务器装的是 GitHub 上 `main` 分支的代码。推送后用同样的参数再运行一次就是更新。漏填的 Google 客户端 ID、联系方式和 Bundle ID 沿用原来的，要去掉就填 `-`；两种登录都没有时不会更新。
- 只开放 80 和 443 端口，没有 SSH，维护用 `az vm run-command`。
- 每天备份一次，同步到备份存储，另一个地区还有一份。备份留 21 天，删掉后 7 天内还能找回。
- 全部删除：`az group delete -n gymgang`，**备份也会一起删掉**。

其他云的 Ubuntu 24.04 主机可以直接用 root 运行 `DOMAIN=域名 APPLE=App的BundleID GOOGLE=客户端ID CONTACT=联系方式 deploy/setup.sh`，但要自己把 `/var/backups/gymgang` 同步到别处。

### 更新前的备份，以及怎么退回旧版

新版启动时可能会升级数据库，**升级后旧版就打不开了**。所以更新前一定要先备份，并确认生成了新文件：

```sh
systemctl start gymgang-backup && ls -l /var/backups/gymgang/db | tail -1
```

`setup.sh` 会在换代码之前先做这一步，备份失败就停下来。

退回的步骤都一样：先停掉服务器（`systemctl stop gymgang`），再备份一次，然后用 `gymgang` 用户对 `gymgang.db` 执行下面对应的语句，最后换回旧代码，启动服务器。要用到 `sqlite3` 命令，没有就先装。

**第 4 版 → 第 3 版。** 第 4 版加入给朋友看的训练模板，只多三张表。`hidden_routines` 记着谁关掉了哪些，要留着，旧版不会用到它；不然以后再升级，关掉的会又给朋友看。再升级后 App 会自己重新传；收藏会丢掉，已经存成自己的不受影响：

```sql
BEGIN IMMEDIATE;
DROP TABLE favorite_routines;
DROP TABLE shared_routines;
PRAGMA user_version = 3;
COMMIT;
```

**第 3 版 → 第 2 版。** 第 3 版加入朋友圈。已经是第 4 版的，要先执行上面那段，再执行这段：

```sql
BEGIN IMMEDIATE;
DROP TABLE reports;
DROP TABLE notices;
DROP TABLE comments;
DROP TABLE likes;
DROP TABLE post_photos;
DROP TABLE deleted_posts;
DROP TABLE posts;
DROP TABLE blocks;
DROP TABLE mutes;
DROP TABLE friend_requests;
DROP TABLE friends;
DROP TABLE profiles;
PRAGMA user_version = 2;
COMMIT;
```

朋友圈的内容会全部丢掉。两种退回都不影响账号和训练数据，以后还能再升级。

### `.env` 里的设置

| 名称 | 作用 |
|---|---|
| `APPLE_AUDIENCES` | 允许登录的 App 的 Bundle ID，必须和 App 完全一致 |
| `GOOGLE_AUDIENCES` | Google Cloud 里的 iOS 客户端 ID，不用 Google 登录就留空 |
| `APPLE_TEAM_ID`、`APPLE_KEY_ID`、`APPLE_PRIVATE_KEY_FILE` | 用户注销账号时撤销 Apple 授权用，上架必填 |
| `DATA_DIR` | 数据目录，要放在会备份的磁盘上 |
| `TRUST_PROXY` | 前面有 Caddy、Nginx 这类反向代理时填 `1`，否则留空 |
| `CONTACT` | 隐私政策、用户协议和技术支持页上显示的联系方式，邮箱或网址 |
| `MAX_USER_MB` | 每个用户的空间上限（MB） |
| `BACKUP_DAYS` | 备份保留多少天，默认 30 |

不要把 `.env` 和 `.p8` 私钥提交到代码仓库。

## 备份

```sh
npm run backup -- /另一块磁盘/备份
```

运行时也能执行。每次在 `db` 里多存一份数据库；图片在 `blobs` 里只存一份，备份和数据在同一块磁盘时不多占空间。超过 `BACKUP_DAYS` 天的数据库会删掉，剩下的数据库都用不到的图片也一起删。

自己加的屏蔽词和放行的词（见下）不在备份里。建议每天定时跑，并把整个文件夹同步到别的机器。用户数据只有这一份，丢了只能靠每个人手机上的那份补回来。

恢复时先停掉服务器，从 `db` 里挑一份复制到空的数据目录，改名为 `gymgang.db`，再把 `blobs` 复制到旁边，然后启动。那份数据库用不到的图片会在启动时清掉。每份备份都带新的编号，各台手机下次同步时会发现云端恢复过，自动把备份之后的内容补传上来，不会用旧内容盖掉手机上的。

## 数据规则

- 内容以明文存在服务器上，**能登录服务器的人都能看到**。请限制访问，并给磁盘加密。
- 进度照片要用户自己打开才上传；关闭后云端立即删除。
- 0.9.0 起 App 去掉了饮食、经期和教练功能，不再上传这几类。旧版传上来的（`food`、`foodLog`、`water`、`fasting`、`cycle`、`client`）照样保留，也照样同步到登录的手机上，注销账号时一起删除。服务器还要接受这几类，旧版 App 才能继续用；其中经期和学员资料要用户打开才收，关闭后立即删除。
- App 不上传从「Apple 健康」读来的训练、体重，也不上传心率和热量。
- 练完只有点了「结束并分享」，App 才会发动态。旧版 App 会在没点就离开时自动发，用 `delay` 晚一会儿公开，服务器照样支持。
- 动态按发布的人选的范围显示：公开、朋友、部分朋友、不给谁看、只有自己。公开动态的文字和训练摘要，拿到链接的人不登录也能看；照片和每组的明细只有登录后才能看。
- 训练卡片只留训练名、组数、时长、总重量、主要动作的成绩和明细（`exercises`）：按顺序列出每个动作的名称、器材和记录方式，以及做完的每一组的重量（公斤）、次数、时长、距离，热身组有标记。同一个超级组的动作在 `superset` 里带同一个小数字，0、没有这个字段或只有一个动作带这个数字都表示不是。谁能看到动态，谁就能看到明细。别的字段一律丢掉，备注、体重、心率、位置不会进来。App 算总重量时不计体重，自重动作只传另外加的重量，免得做一次引体向上就能反推出体重。照片里的拍摄位置由 App 在上传前去掉，服务器不检查。
- 明细最多 50 个动作、每个动作 100 组、一共 500 组、64 KB。只在打开单条动态时返回。通知和网页只给摘要，通知里有明细的带上 `hasExercises`。信息流和个人页再多给一份 `moves`，读的时候从明细算出来：前 12 个动作的名称、器材、记录方式、超级组编号、正式组数和热身组数，不带重量、次数、时长和距离；`moveCount` 是一共几个动作。每个动作还有一份 `bars`，是卡片上那排小柱子的高度：一组一个 1 到 100 的整数，热身在前，按整次训练最重的一组比。写动态时的预览由 App 用同一套算法算，两边都用 `test/bars.json` 里的例子测。旧版 App 发的动态没有明细，以后也不补。用不带明细的卡片编辑动态时，原来有的明细会留着。
- 别人赞过或评论过的非公开动态不能改成公开，不然他们的话也跟着公开了。
- 登录后，训练模板默认给当前的朋友看。本人可以在 App 里关掉某一个或全部，关掉的马上从服务器删掉，并记住不再收。拉黑、删朋友、设了「不让 TA 看」以后也马上看不到；不登录看不到，广场和网页上也没有。
- 模板只留名称、动作（自己建的动作带名称、肌群、器材和记录方式）、组数、次数、重量（公斤）、时长、距离和休息，各组不一样时按组存（`each`）。备注和图片就算传上来也会丢掉。每人最多 100 个，每个最多 50 个动作，最多收藏 200 个。收藏的看不到了就自动拿掉；朋友存成自己的那一份收不回来。
- 删掉的动态马上看不到，照片一天后清理。编号会留着，免得手机上没更新的草稿又把它发出来。
- 自己举报过的动态和评论，自己不会再看到。
- 语音记组的录音不经过服务器：由苹果的语音识别处理，手机支持时在本机完成。用户选了由 Claude 或 GPT 听懂时，App 用用户自己的 key 直接请求 Anthropic 或 OpenAI，文字和 key 都不经过这台服务器。
- 正在进行的训练大约每分钟备份一次，存成单独的草稿，练完或放弃后删除。
- 注销会立即删除全部数据，Apple 授权随后在后台撤销，失败会每小时重试；备份里的旧数据要等过期才删，所以 `BACKUP_DAYS` 不要超过你承诺的期限（自带的隐私政策写的是 30 天）。同步到别处的副本如果留得更久，也要算进去。
- 日志只记请求路径、状态码和耗时。

## 管理朋友圈

- **屏蔽词**：别人看得到的文字，发布前都会查一遍：动态、动作名、评论、名字、分享的模板名和动作名。色情、仇恨、威胁、赌博和违禁品买卖，在朋友之间也不能发；骂人和广告只在广场、广场上的评论和名字里管。只有自己看得到的不查。全部在这台服务器上比对，不发给别人。照片不检查，靠举报。
- **改词表**：自带的词表是自己写的，存在 `src/words.dat` 里，编码过，免得照着绕。`node src/words.ts > words.txt` 解出来，改好后用 `node src/words.ts words.txt` 存回去，再跑 `npm test`，会检查有没有误伤 App 里的文字。只想在自己的服务器上加，就用下面的 `block` 和 `allow`，它们写进数据目录里的 `blocked-words.txt` 和 `allowed-words.txt`，一行一个，也可以直接改，马上生效。
- **举报**：同一条公开动态被 3 个不同的人举报后自动隐藏，等你处理。**服务器不会通知你，请每天看一次**，超过一天没处理的会标出来：

```sh
node src/moderate.ts                      # 列出还没处理的举报，等得最久的在前
node src/moderate.ts show 编号            # 动态、评论或用户的全文和举报，有图片时给一个网址
node src/moderate.ts hide 动态编号        # 隐藏；restore 恢复
node src/moderate.ts delete 编号          # 删除动态或评论
node src/moderate.ts ban 用户编号         # 不能再发东西、改名字、加朋友，发过的别人都看不到；unban 解除后都回来
node src/moderate.ts clear-name 用户编号  # 把名字换成编号；clear-avatar 去掉头像
node src/moderate.ts done 编号            # 看过了，不用处理
node src/moderate.ts block 词             # 加一个屏蔽词；allow 加一个不该拦的
node src/moderate.ts try 一句话           # 看看这句话能不能发
```

服务器运行时也能执行，数据目录同样看 `DATA_DIR`。用 Docker 时在前面加 `docker exec 容器名`；用部署脚本装的在 `/opt/gymgang/Server` 里加 `sudo -u gymgang DATA_DIR=/var/lib/gymgang`。用 `deploy/azure.sh` 装的可以在自己的电脑上直接执行，`名称` 和安装时一样：

```sh
deploy/moderate.sh 名称 show 编号
```

看照片的网址是随机的，一小时后失效，只能看到那条动态的照片或那个人的头像，不要发给别人。在自己的电脑上执行时会给出完整网址，其他时候自己在前面加上服务器的网址。

## 接口

除登录和网页外都要带 `Authorization: Bearer 令牌`。出错时返回 `{"error":{"code":"…"}}`；文字没通过检查时 `code` 是 `blocked_words`，`kind` 是原因（`sexual`、`hate`、`threat`、`illegal`、`abuse`、`ads`，自己加的词是 `other`）。

| 接口 | 作用 |
|---|---|
| `POST /v1/auth/challenge` | 取一次性随机数，写进身份令牌的 nonce |
| `POST /v1/auth/apple`、`/google` | 用身份令牌登录，返回会话令牌 |
| `GET /v1/me`、`DELETE /v1/me` | 账号信息、注销 |
| `POST`、`DELETE /v1/me/identities/{apple,google}` | 绑定、解绑登录方式 |
| `PUT /v1/me/optional` | 同意上传哪些敏感分类 |
| `POST /v1/signout` | 退出，`everywhere` 为真时退出所有设备 |
| `GET /v1/sync?since=游标`、`POST /v1/sync` | 拉取和写入记录，规则见 `src/sync.ts` |
| `/v1/moments/…` | 朋友圈：资料、广场和朋友页、动态、赞、评论、通知、朋友、举报。谁能看到什么见 `src/moments.ts` 开头 |
| `GET /v1/moments/routines`、`GET /v1/moments/people/{用户}/routines[/{模板}]` | 朋友的训练模板：全部朋友的、一个人的、其中一个。规则见 `src/routines.ts` |
| `GET`、`PUT /v1/moments/routines/mine` | 自己给朋友看的和关掉的；`{"on": false}` 全部关掉 |
| `PUT`、`DELETE /v1/moments/routines/{模板}` | 传上自己的一个模板或更新、删掉；`{"on": false}` 只关这一个，之后传来的不收，直到 `{"on": true}` |
| `GET /v1/moments/routines/favorites`、`PUT`、`DELETE /v1/moments/people/{用户}/routines/{模板}/favorite` | 收藏的朋友模板 |
| `GET /`、`/w/{动态}`、`/u/{邀请码}` | 网页，不用登录：介绍、公开的训练、加朋友 |
| `PUT /v1/blobs/{sha256}?kind=分类`、`GET /v1/blobs/{sha256}`、`POST /v1/blobs/missing` | 图片 |

## 测试

```sh
npm install && npm run check && npm test
```

App 端的同步测试也可以对着真实服务器跑：先 `npm run dev`，再给测试进程设环境变量 `TEST_RUNNER_GYMGANG_SERVER=http://localhost:8787`，运行 `SyncTests` 和 `SignedOutRestoreTests`。
