// 自動テスト用の、Google の代わり。必要な所だけを本物の仕様に合わせている。人名や内容はすべて架空。
import { createServer } from "node:http";
import { createHash } from "node:crypto";

const b64 = (s) => Buffer.from(s).toString("base64url");
const at = (d, h = 9, m = 0) => { const t = new Date(); t.setHours(h, m, 0, 0); t.setDate(t.getDate() + d); return t; };
const day = (t) => `${t.getFullYear()}-${String(t.getMonth() + 1).padStart(2, "0")}-${String(t.getDate()).padStart(2, "0")}`;
const PNG = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==";

let seq = 100;
const stamp = (t) => t.toISOString().replace(/[-:]|\.\d+/g, "");
const ics = (start, end) => ["BEGIN:VCALENDAR", "METHOD:REQUEST", "BEGIN:VEVENT", "UID:invite-1@example.net", `DTSTART:${stamp(start)}`, `DTEND:${stamp(end)}`, "SUMMARY:新年の顔合わせ", "LOCATION:会議室A\\, 3階", "ORGANIZER;CN=\"営業部 小林\":mailto:kobayashi@example.net", "END:VEVENT", "END:VCALENDAR"].join("\r\n");
function message({ id = `m${++seq}`, from, to, subject, text, html, date, labels = [], file, invite, images = [], extra = [] }) {
  const parts = [];
  if (text) parts.push({ partId: "0", mimeType: "text/plain", filename: "", body: { size: text.length, data: b64(text) } });
  if (html) parts.push({ partId: "1", mimeType: "text/html", filename: "", body: { size: html.length, data: b64(html) } });
  if (file) parts.push({ partId: "2", mimeType: "application/pdf", filename: file, headers: [], body: { attachmentId: `att-${id}`, size: 48_213 } });
  if (invite) parts.push({ partId: "3", mimeType: "text/calendar", filename: "", body: { size: invite.length, data: b64(invite) } });
  images.forEach(([cid, type], i) => parts.push({ partId: `i${i}`, mimeType: type, filename: "", headers: [{ name: "Content-ID", value: `<${cid}>` }], body: { attachmentId: `img-${id}-${i}`, size: 70 } }));
  return {
    id, labelIds: labels, internalDate: String(+date), snippet: (text ?? "お知らせ").replace(/\s+/g, " ").slice(0, 90).replace(/&/g, "&amp;"),
    payload: {
      mimeType: "multipart/mixed", filename: "", body: { size: 0 }, parts,
      headers: [["From", from], ["To", to], ["Subject", subject], ["Message-ID", `<${id}@example.com>`], ...extra].map(([name, value]) => ({ name, value })),
    },
  };
}
const thread = (id, ...messages) => ({ id, historyId: String(++seq), messages });
const IN = ["INBOX", "UNREAD"];

function personal() {
  const to = "はな <hana@example.com>";
  return {
    email: "hana@example.com", name: "はな", signature: "<div><b>はな</b><br>電話は夕方に</div>", filters: [{ id: "f1", criteria: { from: "library@example.org" }, action: { addLabelIds: ["STARRED"], removeLabelIds: ["SPAM"] } }], vacation: { enableAutoReply: false }, drafts: [], sent: [],
    labels: [["Label_1", "住まい"], ["Label_2", "旅行"], ["Label_3", "学校/お便り"]],
    threads: [
      thread("wallpaper", message({ id: "w1", from: "みどり内装 高橋 <midori@example.net>", to, subject: "壁紙張り替えのお見積もりと日程のご相談", date: at(0, 0, 20), labels: [...IN, "Label_1", "IMPORTANT"], file: "見積書.pdf",
        text: "いつもお世話になっております。みどり内装の高橋です。先日は現地確認のお時間をいただき、ありがとうございました。\n\nリビング（約24㎡）の壁紙張り替えは、税込 138,000 円です。作業は1日で終わります。\n\n日程は、1月15日（金）か1月22日（金）でご用意できます。1月8日（金）までに、ご希望の日をお知らせください。\n\nなお、家具の移動をご希望の場合は、別途 15,000 円を頂戴しております。\n\nどうぞよろしくお願いいたします。" })),
      thread("news", message({ id: "n1", from: "\"市立図書館, 本館\" <library@example.org>", to, subject: "予約資料の準備ができました", date: at(-1, 11, 5), labels: ["INBOX", "STARRED", "CATEGORY_UPDATES"], extra: [["List-Unsubscribe", "<mailto:stop@example.org?subject=stop>, <https://example.org/stop>"]],
        html: "<html><head><style>p{color:#234}</style></head><body><h2>予約資料の準備ができました</h2><p>受け取り期限は<b>1月6日（水）</b>です。</p><table width=900><tr><td>休館日</td><td>12月30日&#12316;1月3日</td></tr></table><img src='https://tracker.example/x.png' width=200 height=80><p><a href='https://example.org/'>利用案内</a></p><script>document.body.innerHTML='だめ'</script></body></html>" })),
      thread("trip", message({ from: "旅の宿 <yado@example.net>", to, subject: "ご予約内容の確認", date: at(-2, 9, 30), labels: ["INBOX", "Label_2"], text: "2月の宿泊を承りました。\n\n詳しくは https://example.net/reserve をご覧ください。" })),
      thread("old", message({ from: "はな <hana@example.com>", to: "写真クラブ <club@example.org>", subject: "新年会の出欠", date: at(-3, 18, 0), labels: ["SENT"], text: "参加します。" })),
      thread("insurance", message({ from: "あおぞら保険 <hoken@example.net>", to, subject: "保険の更新のお知らせ", date: at(-9, 10), labels: [], text: "更新の手続きは不要です。証券は郵送でお届けします。" })),
      thread("spam", message({ from: "懸賞事務局 <spam@example.net>", to, subject: "当選のお知らせ", date: at(-4), labels: ["SPAM", "UNREAD"], text: "おめでとうございます。" })),
    ],
    calendars: [["hana@example.com", "はな", "#0B5C7A", "owner", true], ["family@group.example", "家族", "#6B4FA0", "writer", true], ["holiday@example", "日本の祝日", "#2C7A4B", "reader", true]],
    events: {
      "hana@example.com": [
        { id: "e1", summary: "歯医者", location: "駅前", start: { dateTime: at(0, 10).toISOString() }, end: { dateTime: at(0, 11).toISOString() } },
        { id: "e2", summary: "打ち合わせ", start: { dateTime: at(0, 10, 30).toISOString() }, end: { dateTime: at(0, 12).toISOString() }, attendees: [{ email: "hana@example.com", self: true }, { email: "kobayashi@example.net", displayName: "小林" }] },
      ],
      "family@group.example": [
        { id: "s1", summary: "ピアノ", recurrence: ["RRULE:FREQ=WEEKLY"], start: { dateTime: at(-6, 17).toISOString() }, end: { dateTime: at(-6, 18).toISOString() } },
        { id: "e3", summary: "帰省", start: { date: day(at(1)) }, end: { date: day(at(4)) } },
      ],
      "holiday@example": [{ id: "h1", summary: "元日", start: { date: "2027-01-01" }, end: { date: "2027-01-02" } }],
    },
  };
}
function work() {
  const to = "hana@work.example";
  return {
    email: to, name: "", signature: "", filters: [], vacation: { enableAutoReply: false }, drafts: [], sent: [], labels: [["Label_9", "経理"]],
    threads: [
      thread("meeting",
        message({ id: "k0", from: `はな <${to}>`, to: "営業部 小林 <kobayashi@example.net>", subject: "年明けの打ち合わせについて", date: at(-2, 16, 30), labels: ["SENT"], text: "小林さん\n\n年明けの候補日をいくつかいただけますか。" }),
        message({ id: "k1", from: "営業部 小林 <kobayashi@example.net>", to, subject: "Re: 年明けの打ち合わせについて", date: at(-1, 15, 42), labels: IN, extra: [["References", "<k0@example.com>"], ["Cc", "佐藤 <sato@example.net>"]], text: "お疲れさまです。小林です。\n\n1月7日（木）の午前か、12日（火）の午後で調整できますか。1時間ほどです。" })),
      thread("expense", message({ from: "経理担当 <keiri@example.net>", to, subject: "経費精算の締め切り", date: at(-3, 10), labels: ["INBOX", "Label_9"], text: "12月分の経費精算は、1月5日（火）までに提出をお願いします。" })),
      thread("sale", message({ from: "文具の店 <hello@stationery.example>", to, subject: "手帳の冬セール", date: at(-4, 10), labels: ["INBOX", "CATEGORY_PROMOTIONS"], extra: [["List-Unsubscribe", "<https://stationery.example/stop>"]], text: "全品20%引きです。ぜひご覧ください。" })),
      thread("invite", message({ from: "営業部 小林 <kobayashi@example.net>", to, subject: "招待：新年の顔合わせ", date: at(-5, 10), labels: [], text: "新年の顔合わせの招待です。", invite: ics(at(8, 13), at(8, 14)) })),
    ],
    calendars: [[to, "仕事", "#B4540A", "owner", true]],
    events: { [to]: [{ id: "v1", iCalUID: "invite-1@example.net", summary: "新年の顔合わせ", start: { dateTime: at(8, 13).toISOString() }, end: { dateTime: at(8, 14).toISOString() }, attendees: [{ email: "kobayashi@example.net", organizer: true, responseStatus: "accepted" }, { email: to, self: true, responseStatus: "needsAction" }] }, { id: "w1", summary: "定例会議", start: { dateTime: at(0, 14).toISOString() }, end: { dateTime: at(0, 15).toISOString() } }] },
  };
}

export function start(port = 0) {
  const users = [personal(), work()];
  const codes = new Map();
  let signIns = 0, busyOnce = true;
  const server = createServer(async (req, res) => {
    const chunks = [];
    for await (const c of req) chunks.push(c);
    const raw = Buffer.concat(chunks);
    const url = new URL(req.url, "http://x");
    const send = (status, body) => { res.writeHead(status, { "content-type": "application/json" }); res.end(JSON.stringify(body)); };
    const fail = (status, message, reason) => send(status, { error: { code: status, message, errors: [{ reason }] } });
    try {
      if (url.pathname === "/auth") {
        const code = `code${signIns++}`;
        codes.set(code, url.searchParams);
        const back = `${url.searchParams.get("redirect_uri")}/?state=${encodeURIComponent(url.searchParams.get("state"))}&code=${code}`;
        res.writeHead(302, { location: back });
        return res.end();
      }
      if (url.pathname === "/token") {
        const f = new URLSearchParams(raw.toString());
        if (f.get("client_id") !== "test-id" || f.get("client_secret") !== "test-secret") return send(401, { error: "invalid_client" });
        if (f.get("grant_type") === "authorization_code") {
          const q = codes.get(f.get("code"));
          const v = f.get("code_verifier");
          const seen = q?.get("code_challenge_method") === "S256" ? createHash("sha256").update(v).digest("base64url") : v;
          if (!q || seen !== q.get("code_challenge") || f.get("redirect_uri") !== q.get("redirect_uri")) return send(400, { error: "invalid_grant" });
          const hint = q.get("login_hint");
          const n = hint ? users.findIndex((u) => u.email === hint) : Number(f.get("code").slice(4)) % users.length;
          users[n].scope = q.get("scope");
          return send(200, { access_token: `stale-${n}`, expires_in: 3600, refresh_token: `refresh-${n}`, scope: q.get("scope") });
        }
        const n = f.get("refresh_token")?.match(/^refresh-(\d)$/)?.[1];
        return n ? send(200, { access_token: `access-${n}`, expires_in: 3600 }) : send(400, { error: "invalid_grant" });
      }
      if (url.pathname === "/debug") return send(200, users);
      if (url.pathname === "/debug/arrive") {
        users[0].threads.push(thread("arrived", message({ from: "写真クラブ <club@example.org>", to: users[0].email, subject: "今とどいたメール", date: new Date(), labels: ["INBOX", "UNREAD"], text: "新着の試験です。" })));
        return send(200, {});
      }
      // 最初の通行証（stale）はわざと断り、取り直せるかを試す。
      const n = req.headers.authorization?.match(/^Bearer access-(\d)$/)?.[1];
      if (n === undefined) return fail(401, "Invalid Credentials", "authError");
      if (busyOnce) { busyOnce = false; return fail(429, "Too many requests", "rateLimitExceeded"); }
      const user = users[n];
      const body = raw.length && req.headers["content-type"]?.includes("json") ? JSON.parse(raw) : {};
      if (url.pathname.includes("/calendar/v3/")) return calendar(req.method, url, body, user, send, fail);
      if (url.pathname.includes("/gmail/v1/users/me/")) return gmail(req, url, raw, body, user, send, fail);
      fail(404, "Not Found", "notFound");
    } catch (e) {
      fail(500, String(e?.stack ?? e), "backendError");
    }
  });
  return new Promise((ok) => server.listen(port, "127.0.0.1", () => ok(server)));
}

function gmail(req, url, raw, body, user, send, fail) {
  const p = url.pathname.split("/gmail/v1/users/me/")[1].split("/");
  const q = url.searchParams;
  const m = req.method;
  const labelsOf = (t) => new Set(t.messages.flatMap((x) => x.labelIds));
  if (p[0] === "profile") return send(200, { emailAddress: user.email });
  if (p[0] === "settings") {
    if (m !== "GET" && !user.scope?.includes("gmail.settings.basic")) return fail(403, "Request had insufficient authentication scopes.", "insufficientPermissions");
    if (p[1] === "sendAs") return send(200, { sendAs: [{ displayName: user.name, signature: user.signature, isPrimary: true }] });
    if (p[1] === "vacation") { if (m === "PUT") user.vacation = body; return send(200, user.vacation); }
    if (m === "POST") { const f = { id: `f${++seq}`, ...body }; user.filters.push(f); return send(200, f); }
    if (m === "DELETE") { user.filters = user.filters.filter((f) => f.id !== p[2]); return send(204, {}); }
    return send(200, user.filters.length ? { filter: user.filters } : {});
  }
  if (p[0] === "labels") {
    if (m === "POST") {
      if (user.labels.some(([, name]) => name === body.name)) return fail(409, "Label name exists or conflicts", "aborted");
      user.labels.push([`Label_${++seq}`, body.name]); return send(200, { id: user.labels.at(-1)[0], name: body.name });
    }
    if (m === "PATCH") { user.labels.find(([id]) => id === p[1])[1] = body.name; return send(200, { id: p[1], name: body.name }); }
    if (m === "DELETE") { user.labels = user.labels.filter(([id]) => id !== p[1]); return send(204, {}); }
    const all = [...["INBOX", "SENT", "DRAFT", "SPAM", "TRASH", "STARRED", "UNREAD"].map((id) => ({ id, name: id, type: "system" })), ...user.labels.map(([id, name]) => ({ id, name, type: "user" }))];
    if (!p[1]) return send(200, { labels: all });
    const hit = user.threads.filter((t) => labelsOf(t).has(p[1]));
    return send(200, { ...all.find((l) => l.id === p[1]), threadsTotal: hit.length, threadsUnread: hit.filter((t) => labelsOf(t).has("UNREAD")).length });
  }
  if (p[0] === "threads") {
    if (!p[1]) {
      const want = q.getAll("labelIds"), text = q.get("q");
      let hit = user.threads.filter((t) => want.every((l) => labelsOf(t).has(l)));
      if (q.get("includeSpamTrash") !== "true") hit = hit.filter((t) => !labelsOf(t).has("SPAM") && !labelsOf(t).has("TRASH"));
      if (text?.startsWith("-in:inbox -in:sent")) hit = hit.filter((t) => t.messages.some((x) => !["INBOX", "SENT", "DRAFT"].some((l) => x.labelIds.includes(l))));
      else if (text) hit = hit.filter((t) => JSON.stringify(t.messages.map((x) => [x.snippet, x.payload.headers])).includes(text));
      return send(200, { threads: hit.map(({ id, historyId }) => ({ id, historyId, snippet: "" })), resultSizeEstimate: hit.length });
    }
    const t = user.threads.find((x) => x.id === p[1]);
    if (!t) return fail(404, "Requested entity was not found.", "notFound");
    const change = (add, remove) => { t.historyId = String(++seq); for (const x of t.messages) x.labelIds = [...new Set([...x.labelIds, ...add])].filter((l) => !remove.includes(l)); };
    if (p[2] === "modify") { change(body.addLabelIds, body.removeLabelIds); return send(200, { id: t.id }); }
    if (p[2] === "trash") { change(["TRASH"], ["INBOX"]); return send(200, { id: t.id }); }
    if (p[2] === "untrash") { change([], ["TRASH"]); return send(200, { id: t.id }); }
    if (q.get("format") === "metadata") return send(200, { ...t, messages: t.messages.map((x) => ({ ...x, payload: { headers: x.payload.headers } })) });
    return send(200, t);
  }
  if (p[0] === "messages" && m === "GET" && !p[2]) {
    const all = user.threads.flatMap((t) => t.messages);
    if (!p[1]) return send(200, { messages: all.filter((x) => q.getAll("labelIds").every((l) => x.labelIds.includes(l))).map(({ id }) => ({ id })) });
    const x = all.find((y) => y.id === p[1]);
    return x ? send(200, { ...x, payload: { headers: x.payload.headers } }) : fail(404, "Requested entity was not found.", "notFound");
  }
  if (p[0] === "messages" && p[2] === "attachments") return send(200, { size: 70, data: Buffer.from(PNG, "base64").toString("base64url") });
  // 下書きと送信。大きいものは multipart で届く。
  let message = body.message ?? body;
  if (url.pathname.startsWith("/upload")) {
    const mark = req.headers["content-type"].match(/^multipart\/related; boundary="(.+)"$/)[1];
    const [, meta, mail] = raw.toString("latin1").split(`--${mark}`);
    const json = JSON.parse(Buffer.from(meta.split("\r\n\r\n")[1], "latin1").toString());
    message = { ...(json.message ?? json), raw: Buffer.from(mail.split("\r\n\r\n").slice(1).join("\r\n\r\n"), "latin1").toString("base64url") };
  }
  const store = (label) => {
    const mime = Buffer.from(message.raw, "base64url").toString();
    const head = (name) => mime.match(new RegExp(`^${name}: (.*(?:\\r\\n .*)*)`, "m"))?.[1].replace(/\r\n /g, " ").replace(/\?= =\?/g, "?==?").replace(/=\?UTF-8\?B\?(.*?)\?=/g, (_, x) => Buffer.from(x, "base64").toString()) ?? "";
    const text = Buffer.from(mime.split("base64\r\n\r\n")[1].split("\r\n--")[0], "base64").toString();
    const html = mime.match(/Content-Type: text\/html[^]*?base64\r\n\r\n([^]*?)\r\n--/)?.[1];
    const images = [...mime.matchAll(/Content-Type: (image\/\w+)\r\nContent-ID: <(.+?)>/g)].map((x) => [x[2], x[1]]);
    const x = message_(head, text, label, html && Buffer.from(html, "base64").toString(), images);
    let t = user.threads.find((y) => y.id === message.threadId);
    if (!t) user.threads.unshift((t = { id: `t${++seq}`, messages: [] }));
    t.messages.push(x);
    t.historyId = String(++seq);
    return x;
  };
  const message_ = (head, text, label, html, images) => message_make({ html, images,  from: head("From"), to: head("To"), subject: head("Subject"), text, date: new Date(), labels: [label] });
  const drop = (id) => { for (const t of user.threads) t.messages = t.messages.filter((x) => x.id !== id); user.threads = user.threads.filter((t) => t.messages.length); };
  if (p[0] === "messages" && p[1] === "send") { user.sent.push(message); return send(200, { id: store("SENT").id }); }
  if (p[0] === "drafts") {
    const d = user.drafts.find((x) => x.id === (p[1] === "send" ? body.id : p[1]));
    if (m === "GET" && !p[1]) return send(200, { drafts: user.drafts.map((x) => ({ id: x.id, message: { id: x.message.id } })) });
    if (m === "POST" && !p[1]) { const x = { id: `d${++seq}`, raw: message, message: { id: store("DRAFT").id } }; user.drafts.push(x); return send(200, x); }
    if (!d) return fail(404, "Requested entity was not found.", "notFound");
    drop(d.message.id);
    if (m === "PUT") { d.raw = message; d.message = { id: store("DRAFT").id }; return send(200, d); }
    user.drafts = user.drafts.filter((x) => x !== d);
    if (m === "DELETE") { return send(204, {}); }
    user.sent.push(d.raw); message = d.raw; store("SENT");
    return send(200, {});
  }
  fail(404, "Not Found", "notFound");
}
const message_make = message;

function calendar(m, url, body, user, send, fail) {
  const p = url.pathname.split("/calendar/v3/")[1].split("/").map(decodeURIComponent);
  if (p[0] === "users") return send(200, { items: user.calendars.map(([id, summary, backgroundColor, accessRole, selected], i) => ({ id, summary, backgroundColor, accessRole, selected, primary: i === 0 })) });
  const list = user.events[p[1] === "primary" ? user.email : p[1]];
  if (!list) return fail(404, "Not Found", "notFound");
  if (url.searchParams.get("iCalUID")) return send(200, { items: list.filter((e) => e.iCalUID === url.searchParams.get("iCalUID")) });
  const clean = (e) => { for (const s of ["start", "end"]) for (const k of Object.keys(e[s] ?? {})) if (e[s][k] === null) delete e[s][k]; return e; };
  const time = (w) => +new Date(w.dateTime ?? `${w.date}T00:00:00`);
  if (m === "POST") { const e = clean({ id: `n${++seq}`, ...body }); list.push(e); return send(200, e); }
  if (!p[3]) {
    const from = +new Date(url.searchParams.get("timeMin")), to = +new Date(url.searchParams.get("timeMax"));
    const items = list.filter((e) => !e.instanceOf).flatMap((e) => {
      if (!e.recurrence) return [e];
      return [...Array(60).keys()].map((i) => {
        const id = `${e.id}_${i}`, move = (w) => ({ dateTime: new Date(time(w) + i * 7 * 864e5).toISOString() });
        return list.find((x) => x.id === id) ?? { ...e, id, recurrence: undefined, recurringEventId: e.id, start: move(e.start), end: move(e.end) };
      });
    });
    return send(200, { items: items.filter((e) => e.status !== "cancelled" && time(e.end) > from && time(e.start) < to) });
  }
  let e = list.find((x) => x.id === p[3]);
  if (!e && /_\d+$/.test(p[3])) {
    const s = list.find((x) => x.id === p[3].split("_")[0]), i = Number(p[3].split("_")[1]);
    const move = (w) => ({ dateTime: new Date(time(w) + i * 7 * 864e5).toISOString() });
    e = { ...s, id: p[3], instanceOf: s.id, recurrence: undefined, recurringEventId: s.id, start: move(s.start), end: move(s.end) };
    list.push(e);
  }
  if (!e) return fail(404, "Not Found", "notFound");
  if (m === "GET") return send(200, e);
  if (m === "DELETE") { if (e.instanceOf) e.status = "cancelled"; else list.splice(list.indexOf(e), 1); return send(204, {}); }
  for (const s of ["start", "end"]) if (body[s]) body[s] = { ...e[s], ...body[s] };
  Object.assign(e, body);
  return send(200, clean(e));
}

if (process.argv[1] === new URL(import.meta.url).pathname) {
  const server = await start(Number(process.argv[2] ?? 0));
  console.log(server.address().port);
}
