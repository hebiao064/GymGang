import type { IncomingMessage } from "node:http";

/** 隐私政策和用户协议。改了收集的内容或保留时间，要同时改这里、README 的「数据规则」和 App 的「关于」页 */
type Page = { title: string; updated: string; sections: [heading: string, text: string][] };
type Language = "en" | "zh";

const updated = "2026-12-27";
const pages: Record<string, Record<Language, Page>> = {
  privacy: {
    en: { title: "GymGang Privacy Policy", updated: `Last updated ${updated}`, sections: [
      ["You can use GymGang without an account", "If you do not sign in, everything you record stays on your device and nothing is sent to us. The app has no ads and no analytics."],
      ["What we store when you sign in", "The account ID and email address given by Google or Apple, your device type (such as iPhone), and the content you sync: workouts, exercises, templates, plans, diet, body data and settings, including pictures you added to exercises and foods."],
      ["Uploaded only if you turn it on", "Progress photos, cycle tracking and coaching clients. If you turn one of these off, we delete it from the cloud immediately."],
      ["Never uploaded", "Workouts and weight read from Apple Health, heart rate and calories, and your lifting videos."],
      ["Voice logging", "When you record a set by voice, Apple's speech recognition turns what you say into text: on your device when it supports that, or on Apple's servers when it does not. We never receive the audio, and the app does not keep it. By default your phone also works out what you meant. If you choose Claude or GPT in Settings and enter your own API key, the text of what you said, your current workout, your training plan and the names of exercises are sent straight from your phone to Anthropic or OpenAI, under their terms and your account with them. None of it passes through our server, and audio, body data, diet and your name are never included. Your key stays in your phone's keychain; it is not backed up, synced or sent to us."],
      ["How we use it", "Only to sign you in, back up your records and sync them between your devices. We do not sell or share your data, and we do not use it for advertising."],
      ["Where it is kept", "On a cloud server run by our hosting provider. Connections are encrypted. Data on the server is not end-to-end encrypted, so the operator of the server could technically access it. Server logs contain only the request path, status and duration, not your IP address or content."],
      ["Deleting your data", "In the app, open Profile → Account & sync → Delete account. Your account and cloud data are deleted immediately. Backups may keep a copy for up to 30 days. Records on your phone are kept until you delete the app."],
      ["Children", "GymGang accounts are not intended for children under 13."],
    ] },
    zh: { title: "GymGang 隐私政策", updated: `更新日期：${updated}`, sections: [
      ["不登录也能用", "不登录时，你的所有记录只保存在自己的设备上，不会发给我们。App 没有广告和统计代码。"],
      ["登录后我们保存什么", "Google 或 Apple 提供的账号编号和邮箱、设备类型（如 iPhone），以及你同步的内容：训练、动作、模板、计划、饮食、身体数据和设置，包括你给动作和食物添加的图片。"],
      ["你打开后才上传的", "进度照片、经期记录和学员资料。关闭后，云端的会立即删除。"],
      ["从不上传的", "从 Apple「健康」读取的训练和体重、心率和热量，以及动作分析视频。"],
      ["语音记组", "说一组时，语音由苹果的语音识别转成文字：设备支持时在本机完成，不支持时会发给苹果处理。我们收不到录音，App 也不保存录音。默认也由手机判断你的意思。如果你在设置里选了 Claude 或 GPT 并填了自己的 API key，转好的文字、正在练的训练、长期计划和动作名会从手机直接发给 Anthropic 或 OpenAI，适用它们的条款和你在那里的账号。这些内容不经过我们的服务器，也不包含录音、身体数据、饮食和姓名。key 只存在手机的钥匙串里，不备份、不同步，也不会发给我们。"],
      ["用来做什么", "只用于登录、备份你的记录和在你的设备之间同步。我们不出售、不共享你的数据，也不用于广告。"],
      ["存在哪里", "存在云服务商的服务器上，传输过程加密。服务器上的数据没有端到端加密，服务器的运营者在技术上可以看到。服务器日志只记录请求路径、状态和耗时，不记录你的 IP 地址和内容。"],
      ["怎么删除", "在 App 里打开「我的 → 账号与同步 → 注销账号」，账号和云端数据会立即删除，备份里的副本最多保留 30 天。手机上的记录会保留，直到你删除 App。"],
      ["儿童", "GymGang 账号不面向 13 岁以下的儿童。"],
    ] },
  },
  terms: {
    en: { title: "GymGang Terms of Use", updated: `Last updated ${updated}`, sections: [
      ["Not medical advice", "Plans, calories, strength levels and cycle predictions are estimates based on general formulas. They are not medical advice. If you are injured, ill or pregnant, or feel chest tightness, dizziness or severe pain, stop training and see a doctor."],
      ["Your account", "Keep your Google or Apple account secure. Do not use the service to store illegal content, attack the server or disrupt other people's use. We may close accounts that do."],
      ["Your content", "Your records belong to you. You allow us to store and transmit them only to provide backup and sync."],
      ["The service", "Sync is provided as is and may be interrupted or discontinued. Your phone keeps its own copy of your records, and you can export a backup in the app at any time."],
    ] },
    zh: { title: "GymGang 用户协议", updated: `更新日期：${updated}`, sections: [
      ["不是医疗建议", "训练计划、热量、力量水平和经期推算都是按通用公式得出的参考，不是医疗建议。如果你有伤病、正在怀孕，或训练时感到胸闷、头晕、剧烈疼痛，请停止训练并就医。"],
      ["你的账号", "请保管好你的 Google 或 Apple 账号。不要用本服务存放违法内容、攻击服务器或影响他人使用，否则我们可能关闭账号。"],
      ["你的内容", "你的记录属于你。你只允许我们为了备份和同步而保存、传输它们。"],
      ["关于服务", "同步服务按现状提供，可能中断或停止。手机上始终有一份你自己的记录，你也可以随时在 App 里导出备份。"],
    ] },
  },
};

const escape = (s: string) => s.replace(/[&<>"]/g, (c) => `&#${c.charCodeAt(0)};`);

/** contact 是邮箱或网址 */
export function renderPage(name: string, req: IncomingMessage, url: URL, contact: string): string {
  const asked = url.searchParams.get("lang") ?? String(req.headers["accept-language"] ?? "");
  const language: Language = /^zh/i.test(asked) ? "zh" : "en", page = pages[name]![language];
  const link = contact.includes("@") ? `mailto:${contact}` : contact;
  const sections = [...page.sections.map(([h, t]) => `<h2>${escape(h)}</h2><p>${escape(t)}</p>`)];
  if (contact) sections.push(`<h2>${language === "zh" ? "联系我们" : "Contact"}</h2><p><a href="${escape(link)}">${escape(contact)}</a></p>`);
  return `<!DOCTYPE html><html lang="${language === "zh" ? "zh-Hans" : "en"}"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>${escape(page.title)}</title>
<style>:root{color-scheme:light dark}body{font:17px/1.6 -apple-system,system-ui,sans-serif;max-width:42rem;margin:0 auto;padding:2rem 1.25rem 4rem}h1{font-size:1.7rem;line-height:1.25}h2{font-size:1.1rem;margin:1.8rem 0 .3rem}p{margin:0}small{opacity:.65}</style></head>
<body><p><a href="?lang=${language === "zh" ? "en" : "zh"}">${language === "zh" ? "English" : "简体中文"}</a></p><h1>${escape(page.title)}</h1><small>${escape(page.updated)}</small>${sections.join("")}</body></html>`;
}
