import type { IncomingMessage } from "node:http";
import type { Card } from "./moments.ts";

/** 隐私政策和用户协议。改了收集的内容或保留时间，要同时改这里、README 的「数据规则」和 App 的「关于」页 */
type Page = { title: string; updated: string; sections: [heading: string, text: string][] };
export type Language = "en" | "zh";

const updated = "2026-12-29";
const pages: Record<string, Record<Language, Page>> = {
  privacy: {
    en: { title: "GymGang Privacy Policy", updated: `Last updated ${updated}`, sections: [
      ["You can use GymGang without an account", "If you do not sign in, everything you record stays on your device and nothing is sent to us. The app has no ads and no analytics."],
      ["What we store when you sign in", "The account ID and email address given by Google or Apple, your device type (such as iPhone), and the content you sync: workouts, exercises, templates, plans, body data you entered (such as weight, body fat, measurements and height) and settings, including your units and, if you filled them in, your sex and birth year. Pictures you added to exercises are included. If you use Moments, also your name and avatar, posts, photos, likes, comments, friends, the templates your friends can see, your favorites, and reports you send. We store who your friends are in the app; we never read the contacts on your phone."],
      ["What others see in Moments", "A workout is posted only when you are signed in and tap Finish & share after finishing it. If you tap Finish, or leave without tapping either, nothing is posted. By default it goes to the public feed. You can choose friends only each time, or make friends the default in the app under Profile → Moments. Earlier versions of the app also posted when you left without choosing, unless you had turned that off; the current version does not. A post contains your name, avatar, text, photos and a summary of the workout: its name, number of sets, duration, total weight lifted and main lift. It also lists every exercise you did, including the names of ones you made, with the weight and reps (or time and distance) of each set you completed and which sets were warm-ups. Whoever can see the post can see this list. Public posts, with their likes and comments, are visible to everyone who is signed in. Anyone with the link can see your name, the text and the summary in a browser without signing in, but not the list of sets. Other posts are visible only to the friends you choose. Sets you did not complete and notes you write in a workout stay private, unless you add a note to a post yourself. Body weight, heart rate and location are never included: the total does not count body weight, and bodyweight exercises show only the weight you added."],
      ["Workout templates your friends can see", "When you are signed in, your friends can see your workout templates by default. They see the template's name, its exercises (including ones you made: their name, muscles and equipment), and the sets, reps, weights, time, distance and rest you planned. Notes and pictures are never included. Nobody else can see them, and they are not on the public feed or the web. You can turn off a single template while editing it, or all of them under Profile → Moments. Once you turn a template off, remove the friend or block them, they can no longer see it, and it leaves their favorites; a copy they already saved stays with them. We also store which templates you marked as favorites; the friend is not told."],
      ["Uploaded only if you turn it on", "Progress photos (except those you put in a post). If you turn this off, we delete them from the cloud immediately."],
      ["Uploaded by earlier versions", "Before version 0.9.0, the app could also sync diet records (including food pictures), cycle tracking and client records, the last two only if you turned them on. The app no longer has these features and no longer uploads new records of this kind. What was already uploaded stays in your account, is never shown to anyone else, and is deleted when you delete your account. If you still use an earlier version, turning off cycle tracking or client records there deletes them from the cloud immediately."],
      ["Apple Health", "Used only after you allow it, and only on your devices. If you turn on sync in the iPhone app, it saves your workouts, active calories, weight, body fat and waist to Apple Health, and reads your average heart rate for each workout. It reads your weight and body fat, or workouts from other apps with their calories and heart rate, only when you tap an import button. When you train with the watch app, it reads your heart rate and active calories and saves that workout to Apple Health. What it reads from Apple Health is never uploaded, never sent to an AI company and never used for advertising."],
      ["Never uploaded", "Workouts and body data read from Apple Health, heart rate and calories, and your lifting videos."],
      ["Voice logging", "When you log a set by voice, Apple's speech recognition turns what you say into text: on your device when it supports that, or on Apple's servers when it does not. We never receive the audio, and the app does not keep it. By default your phone also works out what you meant, and the text goes nowhere."],
      ["If you choose Claude or GPT", "Understanding what you say can also be done by Claude (Anthropic) or GPT (OpenAI). This is off until you choose one in the voice settings, enter your own API key and agree to what will be sent. During a workout, the app then sends: the text of what you said (after a follow-up question, also your earlier words and the question); the workout you are doing, with its name, exercises, sets, weights, reps, times, distances and rest; the name and remaining days of your training plan; the names of all exercises in the app, including ones you made; your unit, the weight of your bar and the day of the week. When you are not in a workout, including when you make a template by voice, it sends the text of what you said, the names of your templates and training days, and the exercise names. You can turn that part off separately. Testing your key sends one fixed sentence. Audio, body data, your name and your account are never included. Everything goes straight from your phone to that company, not through our server. It is handled under your own account there and that company's terms and privacy policy, which also decide how long it is kept. Your key stays in your phone's keychain; it is not backed up, synced or sent to us."],
      ["How we use it", "Only to sign you in, back up your records, sync them between your devices, and show your posts and templates to the people you choose. Before text that others can see is posted, our server checks it automatically against a list of blocked words; it is not sent to anyone else for this. When a post, comment or person is reported, we look at the reported content. We do not sell your data, and we do not use it for advertising or to track you."],
      ["Who else handles your data", "The company that hosts our server stores the data for us and must protect it at least as well as this policy describes. Apple or Google handles signing in. Apple handles speech recognition when your device cannot do it. Anthropic or OpenAI receives data only if you choose it, as described above. Nobody else receives your data, unless the law requires us to hand it over."],
      ["Where it is kept", "On a cloud server in the United States, run by our hosting provider. Connections are encrypted. Data on the server is not end-to-end encrypted, so the operator of the server could technically access it. Server logs contain only the request path, status and duration, not your IP address or content."],
      ["Your choices", "You can change your mind at any time. Choose your phone again in the voice settings and nothing more is sent to Claude or GPT; you can also remove your key there. Turn off Apple Health, the microphone, speech recognition, the camera or photos in iPhone Settings. Turn off progress photos or template sharing in the app. You can export all of your records in the app under Profile → Account and backup."],
      ["Deleting your data", "We keep your data until you delete it. In the app, open Profile → Account and backup → Account & sync → Delete account. Your account and cloud data are deleted immediately. Backups may keep a copy for up to 30 days. Records on your phone are kept until you delete the app. You can also delete a single post at any time: it disappears immediately, and its photos are erased from the server within about a day. We keep only its random ID, so that it cannot be posted again by mistake."],
      ["Children", "GymGang accounts are not intended for children under 13."],
    ] },
    zh: { title: "GymGang 隐私政策", updated: `更新日期：${updated}`, sections: [
      ["不登录也能用", "不登录时，你的所有记录只保存在自己的设备上，不会发给我们。App 没有广告和统计代码。"],
      ["登录后我们保存什么", "Google 或 Apple 提供的账号编号和邮箱、设备类型（如 iPhone），以及你同步的内容：训练、动作、模板、计划、你填的身体数据（如体重、体脂率、围度和身高）和设置，设置里有单位，填过的话还有性别和出生年份。你给动作添加的图片也包括在内。用朋友圈时，还有你的名字和头像、动态、照片、赞、评论、朋友关系、朋友能看到的模板、你的收藏和你提交的举报。朋友关系是指你在 App 里加的朋友，我们从不读取手机通讯录。"],
      ["朋友圈里别人能看到什么", "登录后，练完只有点了「结束并分享」，这次训练才会发出去。点「结束」，或者什么都没点就离开，都不会发。默认分享到广场，每次都可以换成只给朋友看，也可以在「我的 → 朋友圈」里把默认改成朋友。旧版 App 会在你没有选就离开时自动发，除非你关掉了；现在的版本不会。一条动态包括你的名字、头像、文字、照片，以及训练摘要：名称、组数、时长、总重量和主要动作的成绩。还会列出你做的每个动作（自己建的动作会带上名称）和做完的每一组的重量、次数（或时长、距离），以及哪几组是热身。谁能看到这条动态，谁就能看到这份明细。广场上的动态和下面的赞、评论，所有登录的人都能看到；拿到链接的人不登录也能在网页上看到你的名字、文字和训练摘要，看不到每组的明细。其他动态只有你选的朋友能看到。没做完的组和训练里写的心得只有你自己看得到，除非你自己把心得加进动态。体重、心率和位置不会出现在动态里：总重量不把体重算进去，自重动作只写另外加的重量。"],
      ["朋友能看到的训练模板", "登录后，你的训练模板默认给朋友看。朋友能看到模板的名称、动作（你自己建的动作会带上名称、肌群和器材）、组数、次数、重量、时长、距离和休息，看不到备注和图片。朋友以外的人看不到，广场和网页上也没有。可以在编辑模板时关掉某一个，或在「我的 → 朋友圈」里全部关掉。关掉、删除朋友或拉黑以后，对方马上就看不到了，收藏里也会拿掉；对方已经存成自己的那一份会留下。我们还会保存你收藏了哪些朋友的模板，不会告诉对方。"],
      ["你打开后才上传的", "进度照片（你自己发到动态里的除外）。关闭后，云端的会立即删除。"],
      ["早期版本上传过的", "0.9.0 以前的 App 还能同步饮食记录（包括食物图片）、经期记录和学员资料，后两样要你自己打开才上传。现在的 App 去掉了这些功能，不再上传新的。以前传上来的留在你的账号里，不会给别人看，注销账号时一起删除。如果你还在用早期版本，在那里关掉经期或学员资料，云端的会立即删除。"],
      ["Apple「健康」", "你允许以后才会用，而且只在你的设备上用。在 iPhone 上打开同步后，App 会把训练、活动热量、体重、体脂率和腰围写进「健康」，并读取每次训练的平均心率。体重、体脂率，以及其他 App 的训练和里面的热量、心率，只在你点了导入时读取。用手表练时，会读取心率和活动热量，并把这次训练写进「健康」。从「健康」读来的内容不会上传，不会发给 AI 公司，也不会用于广告。"],
      ["从不上传的", "从 Apple「健康」读取的训练和身体数据、心率和热量，以及动作分析视频。"],
      ["语音记组", "说一组时，语音由苹果的语音识别转成文字：设备支持时在本机完成，不支持时会发给苹果处理。我们收不到录音，App 也不保存录音。默认也由手机判断你的意思，转好的文字不会发出去。"],
      ["如果你选了 Claude 或 GPT", "你说的话也可以交给 Claude（Anthropic）或 GPT（OpenAI）来理解。这个功能默认关着，要你在语音设置里选一家、填自己的 API key，并同意发送哪些内容以后才会用。训练中会发送：转好的文字（App 反问以后，还有你的上一句和它问的话）；正在练的训练，包括名称、动作、组数、重量、次数、时长、距离和休息；长期计划的名称和还没练的训练日；App 里全部动作的名称，包括你自己建的；你用的单位、杠铃杆的重量和今天星期几。没在训练时，包括用说的来建模板时，会发送：转好的文字、你的模板和训练日的名字，以及动作名称，这一部分可以单独关掉。测试 key 时只发一句固定的话。录音、身体数据、名字和账号都不会发送。这些内容从手机直接发给那家公司，不经过我们的服务器，按你在那里的账号、它的条款和隐私政策处理，保存多久也由它决定。key 只存在手机的钥匙串里，不备份、不同步，也不会发给我们。"],
      ["用来做什么", "只用于登录、备份你的记录、在你的设备之间同步，以及把动态和模板给你选的人看。别人看得到的文字，发布前由我们的服务器自动对照屏蔽词表检查，不会为此发给别人。有人举报动态、评论或个人时，我们会查看被举报的内容。我们不出售你的数据，不用于广告，也不跟踪你。"],
      ["还有谁会经手", "给我们提供服务器的公司替我们存放数据，它对数据的保护不能低于这份政策写的。登录由 Apple 或 Google 处理。设备不能自己识别语音时，由苹果处理。只有你选了 Anthropic 或 OpenAI，它才会收到上面写的那些内容。除此以外不会给别人，除非法律要求我们提供。"],
      ["存在哪里", "存在美国的云服务器上，由云服务商运营，传输过程加密。服务器上的数据没有端到端加密，服务器的运营者在技术上可以看到。服务器日志只记录请求路径、状态和耗时，不记录你的 IP 地址和内容。"],
      ["你可以随时改主意", "在语音设置里改回由手机听懂，就不会再发给 Claude 或 GPT，也可以在那里删掉 key。Apple「健康」、麦克风、语音识别、相机和照片，在 iPhone 的「设置」里关。进度照片和给朋友看模板，在 App 里关。所有记录都可以在「我的 → 账号与备份」里导出。"],
      ["怎么删除", "你的数据会一直保存到你删除为止。在 App 里打开「我的 → 账号与备份 → 账号与同步 → 注销账号」，账号和云端数据会立即删除，备份里的副本最多保留 30 天。手机上的记录会保留，直到你删除 App。你也可以随时删掉单条动态：别人马上就看不到，照片大约一天内从服务器上清除，只留下它的随机编号，防止被误发回来。"],
      ["儿童", "GymGang 账号不面向 13 岁以下的儿童。"],
    ] },
  },
  terms: {
    en: { title: "GymGang Terms of Use", updated: `Last updated ${updated}`, sections: [
      ["Agreeing to these terms", "By signing in you agree to these terms. The app asks you once more before your first post or comment. You can record your workouts without signing in."],
      ["Not medical advice", "Plans, calories and strength levels are estimates based on general formulas. They are not medical advice. If you are injured, ill or pregnant, or feel chest tightness, dizziness or severe pain, stop training and see a doctor."],
      ["Your account", "Keep your Google or Apple account secure. Do not use the service to store illegal content, attack the server or disrupt other people's use. We may close accounts that do."],
      ["Your content", "Your records belong to you. You allow us to store and transmit them only to provide backup and sync, and to show your posts and templates to the people you choose."],
      ["Community rules", "There is no tolerance for objectionable content or abusive users. In Moments and in anything your friends can see, including names and workout templates, do not post harassment, insults, threats or hate; sexual or violent content; anything that sexualizes or endangers children; illegal goods, gambling, or the sale of drugs including steroids; advertising, spam or scams; or other people's photos and private information without their consent. Do not pretend to be someone else."],
      ["If someone breaks the rules", "Text with blocked words is refused before it is posted. We remove content that breaks these rules. We may ban the person who posted it: they can no longer post, comment, share templates, change their name or add friends, and other people no longer see anything they posted. In serious cases, or if it happens again, we may close their account."],
      ["Reporting and blocking", "To report a post, tap ·· on it. To report a comment, touch and hold it. To report a person, open their profile. What you report disappears from your own feed immediately, and public posts reported by several people are hidden until we have checked them. You can also block a person, so that neither of you sees the other. If you cannot report something in the app, or think we made a mistake, contact us."],
      ["The service", "Sync is provided as is and may be interrupted or discontinued. Your phone keeps its own copy of your records, and you can export a backup in the app at any time."],
    ] },
    zh: { title: "GymGang 用户协议", updated: `更新日期：${updated}`, sections: [
      ["同意这份协议", "登录就表示你同意这份协议。第一次发动态或评论前，App 会再请你确认一次。不登录也可以记录训练。"],
      ["不是医疗建议", "训练计划、热量和力量水平都是按通用公式得出的参考，不是医疗建议。如果你有伤病、正在怀孕，或训练时感到胸闷、头晕、剧烈疼痛，请停止训练并就医。"],
      ["你的账号", "请保管好你的 Google 或 Apple 账号。不要用本服务存放违法内容、攻击服务器或影响他人使用，否则我们可能关闭账号。"],
      ["你的内容", "你的记录属于你。你只允许我们为了备份和同步、以及把动态和模板给你选的人看，而保存、传输它们。"],
      ["社区规则", "我们不容忍不良内容和辱骂、骚扰他人的用户。在朋友圈，以及朋友能看到的地方（包括名字和训练模板），不能发：骚扰、辱骂、威胁和仇恨的内容；色情和暴力的内容；把未成年人当作性对象或危害他们的内容；违禁品、赌博和药物（包括类固醇）买卖；广告、垃圾信息和诈骗；未经同意的别人的照片和隐私。也不能冒充别人。"],
      ["违反规则会怎样", "带有屏蔽词的文字发不出去。违反规则的内容会被我们删除。发布的人可能被禁止：不能再发动态、评论和模板，不能改名字和加朋友，以前发的别人也看不到了。情节严重或再犯的，我们可能关闭账号。"],
      ["举报和拉黑", "举报动态，点它的「··」；举报评论，长按那条评论；举报个人，打开 TA 的主页。你举报的内容马上不再给你看；公开动态被几个人举报后会先隐藏，等我们检查。你也可以拉黑对方，之后互相都看不到。App 里举报不了，或者觉得我们处理错了，请联系我们。"],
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

/** contact 是邮箱或网址，来自环境变量 CONTACT，不写在代码里：别人自己搭的服务器要显示他们自己的 */
const contactLink = (contact: string, text = contact) => `<a href="${escape(contact.includes("@") ? `mailto:${contact}` : contact)}">${escape(text)}</a>`;
const contactSection = (l: Language, contact: string) => contact && `<h2 id="contact">${l === "zh" ? "联系我们" : "Contact us"}</h2><p>${contactLink(contact)}</p>`;

export function renderPage(name: string, language: Language, contact: string): string {
  const page = pages[name]![language];
  // 正文里说到联系我们的地方，直接点开就能写信
  const linked = (t: string) => contact ? escape(t).replace(/contact us|联系我们/g, (words) => contactLink(contact, words)) : escape(t);
  const sections = page.sections.map(([h, t]) => `<h2>${escape(h)}</h2><p>${linked(t)}</p>`);
  return layout(language, page.title, `<h1>${escape(page.title)}</h1><small>${escape(page.updated)}</small>${sections.join("")}${contactSection(language, contact)}`);
}

const support = {
  en: { title: "GymGang Support", intro: "GymGang is a strength training log for iPhone and Apple Watch. Questions, problems or feedback? Write to us.",
    sections: [
      ["Delete your account", "In the app, open Profile → Account and backup → Account & sync → Delete account. Your account and cloud data are deleted immediately, and backups may keep a copy for up to 30 days. If you no longer have the app, install it again and sign in first."],
      ["Report a post or a person", "To report a post, tap ·· on it. To report a comment, touch and hold it. To report a person, open their profile. If you cannot do it in the app, write to us."],
    ] },
  zh: { title: "GymGang 技术支持", intro: "GymGang 是 iPhone 和 Apple Watch 上的力量训练记录。有疑问、遇到问题或有建议，写信给我们。",
    sections: [
      ["删除账号", "在 App 里打开「我的 → 账号与备份 → 账号与同步 → 注销账号」。账号和云端数据会立即删除，备份里的副本最多保留 30 天。如果 App 已经删了，要先重新装上并登录。"],
      ["举报动态或个人", "举报动态，点它的「··」；举报评论，长按那条评论；举报个人，打开 TA 的主页。App 里举报不了的，写信给我们。"],
    ] },
};

/** App Store 要填的技术支持网址：打开就看得到怎么联系，不收集任何东西 */
export function renderSupport(l: Language, contact: string): string {
  const { title, intro, sections } = support[l];
  return layout(l, title, `<h1>${title}</h1><p>${intro}</p>${contactSection(l, contact)}${sections.map(([h, t]) => `<h2>${h}</h2><p>${t}</p>`).join("")}<footer><small>${policies(l)}</small></footer>`);
}

// MARK: 分享出去的页面

const about = {
  en: { text: "A strength training log for iPhone and Apple Watch. Log sets by tapping or by voice, see what to load on the bar, and share workouts with friends.", open: "Open in GymGang", missing: "The button only works on an iPhone with GymGang installed.", privacy: "Privacy", terms: "Terms", support: "Support", friend: "A friend", invites: "invites you to train together" },
  zh: { text: "iPhone 和 Apple Watch 上的力量训练记录。点一下或说一句就能记一组，看得到杠铃该装哪些片，练完可以和朋友分享。", open: "在 GymGang 里打开", missing: "装了 GymGang 的 iPhone 才能打开。", privacy: "隐私政策", terms: "用户协议", support: "技术支持", friend: "一位朋友", invites: "邀请你一起训练" },
};
const policies = (l: Language) => `<a href="/privacy?lang=${l}">${about[l].privacy}</a> · <a href="/terms?lang=${l}">${about[l].terms}</a>`;
const links = (l: Language) => `${policies(l)} · <a href="/support?lang=${l}">${about[l].support}</a>`;
const footer = (l: Language) => `<footer><small>${about[l].text}<br>${links(l)}</small></footer>`;
const button = (l: Language, link: string) => `<a class="button" href="${escape(link)}">${about[l].open}</a><p><small>${about[l].missing}</small></p>`;

export const renderIntro = (l: Language): string => layout(l, "GymGang", `<h1>GymGang</h1><p>${about[l].text}</p><footer><small>${links(l)}</small></footer>`);

export function renderInvite(l: Language, code: string, name: string): string {
  const title = `${name || about[l].friend} ${about[l].invites}`;
  return layout(l, title, `<h1>${escape(title)}</h1>${button(l, `gymgang://friend/${code}`)}${footer(l)}`, true);
}

export function renderPost(l: Language, id: string, post: { author: string; text: string; card: Card | null }): string {
  const name = post.author || about[l].friend, { text, card } = post;
  const summary = card && `<div class="card">${card.name ? `<b>${escape(card.name)}</b><br>` : ""}${[statsText(l, card), liftText(card)].filter(Boolean).map(escape).join("<br>")}</div>`;
  return layout(l, card?.name ? `${name} · ${card.name}` : name, `<h1>${escape(name)}</h1>${text ? `<p class="text">${escape(text)}</p>` : ""}${summary ?? ""}${button(l, `gymgang://post/${id}`)}${footer(l)}`, true);
}

/** 处理举报的人看的，只有图片 */
export const renderReview = (token: string, count: number): string => layout("zh", "举报的图片", `<h1>举报的图片</h1><p><small>一小时内有效，不要把网址发给别人。</small></p>${Array.from({ length: count }, (_, i) => `<p><img src="/review/${token}/${i}" alt="第 ${i + 1} 张" style="max-width:100%;margin-top:1rem"></p>`).join("")}`, true);

function statsText(l: Language, card: Card): string {
  const minutes = Math.round(card.seconds / 60), h = Math.floor(minutes / 60), m = minutes % 60, volume = Math.round(card.isPounds ? card.volumeKg / 0.45359237 : card.volumeKg);
  const duration = l === "zh" ? [h && `${h} 小时`, m && `${m} 分钟`] : [h && `${h} h`, m && `${m} min`];
  return [card.sets && (l === "zh" ? `${card.sets} 组` : `${card.sets} sets`), duration.filter(Boolean).join(" "), volume && `${volume.toLocaleString("en-US")} ${card.isPounds ? "lb" : "kg"}`].filter(Boolean).join(" · ");
}
function liftText({ lift, weightKg, reps, isPounds }: Card): string {
  const weight = Math.round((isPounds ? weightKg / 0.45359237 : weightKg) * 10) / 10;
  return lift && [lift, weight && `${weight} ${isPounds ? "lb" : "kg"}`, reps && `× ${reps}`].filter(Boolean).join(" ");
}
