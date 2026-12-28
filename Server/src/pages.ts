import type { IncomingMessage } from "node:http";
import type { Card } from "./moments.ts";

/** 隐私政策和用户协议。改了收集的内容或保留时间，要同时改这里、README 的「数据规则」和 App 的「关于」页 */
type Page = { title: string; updated: string; sections: [heading: string, text: string][] };
export type Language = "en" | "zh";

const updated = "2026-12-28";
const pages: Record<string, Record<Language, Page>> = {
  privacy: {
    en: { title: "GymGang Privacy Policy", updated: `Last updated ${updated}`, sections: [
      ["You can use GymGang without an account", "If you do not sign in, everything you record stays on your device and nothing is sent to us. The app has no ads and no analytics."],
      ["What we store when you sign in", "The account ID and email address given by Google or Apple, your device type (such as iPhone), and the content you sync: workouts, exercises, templates, plans, body data and settings, including pictures you added to exercises. If you use Moments, also your name and avatar, posts, photos, likes, comments, friends, the templates your friends can see, your favorites, and reports you send."],
      ["What others see in Moments", "A workout is posted only when you are signed in and tap Finish & share after finishing it. If you tap Finish, or leave without tapping either, nothing is posted. By default it goes to the public feed. You can choose friends only each time, or make friends the default in the app under Profile → Moments. Earlier versions of the app also posted when you left without choosing, unless you had turned that off; the current version does not. A post contains your name, avatar, text, photos and a summary of the workout: its name, number of sets, duration, total weight lifted and main lift. It also lists every exercise you did, including the names of ones you made, with the weight and reps (or time and distance) of each set you completed and which sets were warm-ups. Whoever can see the post can see this list. Public posts, with their likes and comments, are visible to everyone who is signed in. Anyone with the link can see your name, the text and the summary in a browser without signing in, but not the list of sets. Other posts are visible only to the friends you choose. Sets you did not complete and notes you write in a workout stay private, unless you add a note to a post yourself. Body weight, heart rate and location are never included: the total does not count body weight, and bodyweight exercises show only the weight you added."],
      ["Workout templates your friends can see", "When you are signed in, your friends can see your workout templates by default. They see the template's name, its exercises (including ones you made: their name, muscles and equipment), and the sets, reps, weights, time, distance and rest you planned. Notes and pictures are never included. Nobody else can see them, and they are not on the public feed or the web. You can turn off a single template while editing it, or all of them under Profile → Moments. Once you turn a template off, remove the friend or block them, they can no longer see it, and it leaves their favorites; a copy they already saved stays with them. We also store which templates you marked as favorites; the friend is not told."],
      ["Uploaded only if you turn it on", "Progress photos (except those you put in a post). If you turn this off, we delete them from the cloud immediately."],
      ["Uploaded by earlier versions", "Before version 0.9.0, the app could also sync diet records (including food pictures), cycle tracking and client records, the last two only if you turned them on. The app no longer has these features and no longer uploads new records of this kind. What was already uploaded stays in your account, is never shown to anyone else, and is deleted when you delete your account. If you still use an earlier version, turning off cycle tracking or client records there deletes them from the cloud immediately."],
      ["Never uploaded", "Workouts and weight read from Apple Health, heart rate and calories, and your lifting videos."],
      ["Voice logging", "When you record a set by voice, Apple's speech recognition turns what you say into text: on your device when it supports that, or on Apple's servers when it does not. We never receive the audio, and the app does not keep it. By default your phone also works out what you meant. If you choose Claude or GPT in the voice settings and enter your own API key, the text of what you said, your current workout, your training plan and the names of exercises are sent straight from your phone to Anthropic or OpenAI, under their terms and your account with them. None of it passes through our server, and audio, body data and your name are never included. Your key stays in your phone's keychain; it is not backed up, synced or sent to us."],
      ["How we use it", "Only to sign you in, back up your records, sync them between your devices, and show your posts and templates to the people you choose. When a post, comment or person is reported, we look at the reported content. We do not sell your data, and we do not use it for advertising."],
      ["Where it is kept", "On a cloud server run by our hosting provider. Connections are encrypted. Data on the server is not end-to-end encrypted, so the operator of the server could technically access it. Server logs contain only the request path, status and duration, not your IP address or content."],
      ["Deleting your data", "In the app, open Profile → Account and backup → Account & sync → Delete account. Your account and cloud data are deleted immediately. Backups may keep a copy for up to 30 days. Records on your phone are kept until you delete the app. You can also delete a single post at any time: it disappears immediately, and its photos are erased from the server within about a day. We keep only its random ID, so that it cannot be posted again by mistake."],
      ["Children", "GymGang accounts are not intended for children under 13."],
    ] },
    zh: { title: "GymGang 隐私政策", updated: `更新日期：${updated}`, sections: [
      ["不登录也能用", "不登录时，你的所有记录只保存在自己的设备上，不会发给我们。App 没有广告和统计代码。"],
      ["登录后我们保存什么", "Google 或 Apple 提供的账号编号和邮箱、设备类型（如 iPhone），以及你同步的内容：训练、动作、模板、计划、身体数据和设置，包括你给动作添加的图片。用朋友圈时，还有你的名字和头像、动态、照片、赞、评论、朋友关系、朋友能看到的模板、你的收藏和你提交的举报。"],
      ["朋友圈里别人能看到什么", "登录后，练完只有点了「结束并分享」，这次训练才会发出去。点「结束」，或者什么都没点就离开，都不会发。默认分享到广场，每次都可以换成只给朋友看，也可以在「我的 → 朋友圈」里把默认改成朋友。旧版 App 会在你没有选就离开时自动发，除非你关掉了；现在的版本不会。一条动态包括你的名字、头像、文字、照片，以及训练摘要：名称、组数、时长、总重量和主要动作的成绩。还会列出你做的每个动作（自己建的动作会带上名称）和做完的每一组的重量、次数（或时长、距离），以及哪几组是热身。谁能看到这条动态，谁就能看到这份明细。广场上的动态和下面的赞、评论，所有登录的人都能看到；拿到链接的人不登录也能在网页上看到你的名字、文字和训练摘要，看不到每组的明细。其他动态只有你选的朋友能看到。没做完的组和训练里写的心得只有你自己看得到，除非你自己把心得加进动态。体重、心率和位置不会出现在动态里：总重量不把体重算进去，自重动作只写另外加的重量。"],
      ["朋友能看到的训练模板", "登录后，你的训练模板默认给朋友看。朋友能看到模板的名称、动作（你自己建的动作会带上名称、肌群和器材）、组数、次数、重量、时长、距离和休息，看不到备注和图片。朋友以外的人看不到，广场和网页上也没有。可以在编辑模板时关掉某一个，或在「我的 → 朋友圈」里全部关掉。关掉、删除朋友或拉黑以后，对方马上就看不到了，收藏里也会拿掉；对方已经存成自己的那一份会留下。我们还会保存你收藏了哪些朋友的模板，不会告诉对方。"],
      ["你打开后才上传的", "进度照片（你自己发到动态里的除外）。关闭后，云端的会立即删除。"],
      ["早期版本上传过的", "0.9.0 以前的 App 还能同步饮食记录（包括食物图片）、经期记录和学员资料，后两样要你自己打开才上传。现在的 App 去掉了这些功能，不再上传新的。以前传上来的留在你的账号里，不会给别人看，注销账号时一起删除。如果你还在用早期版本，在那里关掉经期或学员资料，云端的会立即删除。"],
      ["从不上传的", "从 Apple「健康」读取的训练和体重、心率和热量，以及动作分析视频。"],
      ["语音记组", "说一组时，语音由苹果的语音识别转成文字：设备支持时在本机完成，不支持时会发给苹果处理。我们收不到录音，App 也不保存录音。默认也由手机判断你的意思。如果你在语音设置里选了 Claude 或 GPT 并填了自己的 API key，转好的文字、正在练的训练、长期计划和动作名会从手机直接发给 Anthropic 或 OpenAI，适用它们的条款和你在那里的账号。这些内容不经过我们的服务器，也不包含录音、身体数据和姓名。key 只存在手机的钥匙串里，不备份、不同步，也不会发给我们。"],
      ["用来做什么", "只用于登录、备份你的记录、在你的设备之间同步，以及把动态和模板给你选的人看。有人举报动态、评论或个人时，我们会查看被举报的内容。我们不出售你的数据，也不用于广告。"],
      ["存在哪里", "存在云服务商的服务器上，传输过程加密。服务器上的数据没有端到端加密，服务器的运营者在技术上可以看到。服务器日志只记录请求路径、状态和耗时，不记录你的 IP 地址和内容。"],
      ["怎么删除", "在 App 里打开「我的 → 账号与备份 → 账号与同步 → 注销账号」，账号和云端数据会立即删除，备份里的副本最多保留 30 天。手机上的记录会保留，直到你删除 App。你也可以随时删掉单条动态：别人马上就看不到，照片大约一天内从服务器上清除，只留下它的随机编号，防止被误发回来。"],
      ["儿童", "GymGang 账号不面向 13 岁以下的儿童。"],
    ] },
  },
  terms: {
    en: { title: "GymGang Terms of Use", updated: `Last updated ${updated}`, sections: [
      ["Not medical advice", "Plans, calories and strength levels are estimates based on general formulas. They are not medical advice. If you are injured, ill or pregnant, or feel chest tightness, dizziness or severe pain, stop training and see a doctor."],
      ["Your account", "Keep your Google or Apple account secure. Do not use the service to store illegal content, attack the server or disrupt other people's use. We may close accounts that do."],
      ["Your content", "Your records belong to you. You allow us to store and transmit them only to provide backup and sync, and to show your posts and templates to the people you choose."],
      ["Community rules", "In Moments, do not post harassment, threats or hate; sexual or violent content; illegal goods, gambling, or the sale of drugs including steroids; spam or scams; or other people's photos and private information without their consent. There is no tolerance for objectionable content or abusive users."],
      ["Reporting and blocking", "Tap ·· on a post, comment or profile to report it, or block the person so that neither of you sees the other. Public posts reported by several people are hidden until we have checked them. We remove content that breaks these rules and may stop the person from posting or close their account. If you think we made a mistake, contact us."],
      ["The service", "Sync is provided as is and may be interrupted or discontinued. Your phone keeps its own copy of your records, and you can export a backup in the app at any time."],
    ] },
    zh: { title: "GymGang 用户协议", updated: `更新日期：${updated}`, sections: [
      ["不是医疗建议", "训练计划、热量和力量水平都是按通用公式得出的参考，不是医疗建议。如果你有伤病、正在怀孕，或训练时感到胸闷、头晕、剧烈疼痛，请停止训练并就医。"],
      ["你的账号", "请保管好你的 Google 或 Apple 账号。不要用本服务存放违法内容、攻击服务器或影响他人使用，否则我们可能关闭账号。"],
      ["你的内容", "你的记录属于你。你只允许我们为了备份和同步、以及把动态和模板给你选的人看，而保存、传输它们。"],
      ["社区规则", "在朋友圈里，不能发骚扰、威胁和仇恨的内容，色情和暴力的内容，违禁品、赌博和药物（包括类固醇）买卖，垃圾广告和诈骗，也不能未经同意发别人的照片和隐私。我们不容忍违规内容和辱骂他人的用户。"],
      ["举报和拉黑", "点动态、评论或个人主页上的「··」可以举报；也可以拉黑对方，之后互相都看不到。公开动态被几个人举报后会先隐藏，等我们检查。违反规则的内容会被删除，发布的人可能被禁止发布或关闭账号。如果你觉得处理错了，请联系我们。"],
      ["关于服务", "同步服务按现状提供，可能中断或停止。手机上始终有一份你自己的记录，你也可以随时在 App 里导出备份。"],
    ] },
  },
};

const escape = (s: string) => s.replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`);

export function languageOf(req: IncomingMessage, url: URL): Language {
  return /^zh/i.test(url.searchParams.get("lang") ?? String(req.headers["accept-language"] ?? "")) ? "zh" : "en";
}

function layout(language: Language, title: string, body: string, isPrivate = false): string {
  return `<!DOCTYPE html><html lang="${language === "zh" ? "zh-Hans" : "en"}"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">${isPrivate ? '<meta name="robots" content="noindex">' : ""}<title>${escape(title)}</title>
<style>:root{color-scheme:light dark;--ink:#1b1b1b;--ink2:#5e5e5e;--page:#fff;--fill:#f6f6f6;--link:#1851b4}@media(prefers-color-scheme:dark){:root{--ink:#f0f0f0;--ink2:#b9b9b9;--page:#121212;--fill:#1f1f1f;--link:#8fb1f7}}
body{font:17px/1.6 -apple-system,system-ui,sans-serif;max-width:42rem;margin:0 auto;padding:2rem 1.25rem 4rem;color:var(--ink);background:var(--page);overflow-wrap:anywhere}h1{font-size:1.7rem;line-height:1.25}h2{font-size:1.1rem;margin:1.8rem 0 .3rem}p{margin:0}small{color:var(--ink2)}a{color:var(--link)}
.text{white-space:pre-line;font-size:1.2rem;margin:.5rem 0 1.25rem}.card{background:var(--fill);border-radius:18px;padding:1rem 1.25rem}.card b{font-size:1.5rem}.button{display:block;background:#2c6bed;color:#fff;text-decoration:none;text-align:center;font-weight:600;border-radius:29px;line-height:58px;margin:2rem 0 1rem}footer{margin-top:3rem}</style></head>
<body><p><a href="?lang=${language === "zh" ? "en" : "zh"}">${language === "zh" ? "English" : "简体中文"}</a></p>${body}</body></html>`;
}

/** contact 是邮箱或网址 */
export function renderPage(name: string, language: Language, contact: string): string {
  const page = pages[name]![language], link = contact.includes("@") ? `mailto:${contact}` : contact;
  const sections = page.sections.map(([h, t]) => `<h2>${escape(h)}</h2><p>${escape(t)}</p>`);
  if (contact) sections.push(`<h2>${language === "zh" ? "联系我们" : "Contact"}</h2><p><a href="${escape(link)}">${escape(contact)}</a></p>`);
  return layout(language, page.title, `<h1>${escape(page.title)}</h1><small>${escape(page.updated)}</small>${sections.join("")}`);
}

// MARK: 分享出去的页面

const about = {
  en: { text: "A strength training log for iPhone and Apple Watch. Log sets by tapping or by voice, see what to load on the bar, and share workouts with friends.", open: "Open in GymGang", missing: "The button only works on an iPhone with GymGang installed.", privacy: "Privacy", terms: "Terms", friend: "A friend", invites: "invites you to train together" },
  zh: { text: "iPhone 和 Apple Watch 上的力量训练记录。点一下或说一句就能记一组，看得到杠铃该装哪些片，练完可以和朋友分享。", open: "在 GymGang 里打开", missing: "装了 GymGang 的 iPhone 才能打开。", privacy: "隐私政策", terms: "用户协议", friend: "一位朋友", invites: "邀请你一起训练" },
};
const footer = (l: Language) => `<footer><small>${about[l].text}<br><a href="/privacy?lang=${l}">${about[l].privacy}</a> · <a href="/terms?lang=${l}">${about[l].terms}</a></small></footer>`;
const button = (l: Language, link: string) => `<a class="button" href="${escape(link)}">${about[l].open}</a><p><small>${about[l].missing}</small></p>`;

export const renderIntro = (l: Language): string => layout(l, "GymGang", `<h1>GymGang</h1><p>${about[l].text}</p><footer><small><a href="/privacy?lang=${l}">${about[l].privacy}</a> · <a href="/terms?lang=${l}">${about[l].terms}</a></small></footer>`);

export function renderInvite(l: Language, code: string, name: string): string {
  const title = `${name || about[l].friend} ${about[l].invites}`;
  return layout(l, title, `<h1>${escape(title)}</h1>${button(l, `gymgang://friend/${code}`)}${footer(l)}`, true);
}

export function renderPost(l: Language, id: string, post: { author: string; text: string; card: Card | null }): string {
  const name = post.author || about[l].friend, { text, card } = post;
  const summary = card && `<div class="card">${card.name ? `<b>${escape(card.name)}</b><br>` : ""}${[statsText(l, card), liftText(card)].filter(Boolean).map(escape).join("<br>")}</div>`;
  return layout(l, card?.name ? `${name} · ${card.name}` : name, `<h1>${escape(name)}</h1>${text ? `<p class="text">${escape(text)}</p>` : ""}${summary ?? ""}${button(l, `gymgang://post/${id}`)}${footer(l)}`, true);
}

function statsText(l: Language, card: Card): string {
  const minutes = Math.round(card.seconds / 60), h = Math.floor(minutes / 60), m = minutes % 60, volume = Math.round(card.isPounds ? card.volumeKg / 0.45359237 : card.volumeKg);
  const duration = l === "zh" ? [h && `${h} 小时`, m && `${m} 分钟`] : [h && `${h} h`, m && `${m} min`];
  return [card.sets && (l === "zh" ? `${card.sets} 组` : `${card.sets} sets`), duration.filter(Boolean).join(" "), volume && `${volume.toLocaleString("en-US")} ${card.isPounds ? "lb" : "kg"}`].filter(Boolean).join(" · ");
}
function liftText({ lift, weightKg, reps, isPounds }: Card): string {
  const weight = Math.round((isPounds ? weightKg / 0.45359237 : weightKg) * 10) / 10;
  return lift && [lift, weight && `${weight} ${isPounds ? "lb" : "kg"}`, reps && `× ${reps}`].filter(Boolean).join(" ");
}
