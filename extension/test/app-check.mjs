// 動いている ClaudeMail.app に、拡張機能からつなぐ（scripts/check-app.sh から呼ばれる）。
import assert from "node:assert/strict";
import { existsSync } from "node:fs";
import { connect } from "./client.mjs";

const [shots, google] = process.argv.slice(2);
async function until(name) {
  for (let i = 0; i < 1700; i++) {
    if (existsSync(`${shots}/${name}`)) return;
    await new Promise((r) => setTimeout(r, 200));
  }
  throw new Error(`アプリが「${name}」まで進みませんでした`);
}

const parts = (process.env.CLAUDEMAIL_TEST_PARTS || "list calendar mail write").split(" ");

if (parts.includes("write")) {
  await until("ready");

  const { client, tool } = await connect();
  const handoff_id = "TESTTEST";
  const read = await tool("read_mail", { handoff_id });
  assert.equal(read.isError, false, read.text);
  assert.match(read.text, /138,000/);
  assert.match(read.text, /結論を先に書く/);
  const body = [
    "みどり内装 高橋様",
    "",
    "お見積もりをありがとうございます。日程は、1月22日（金）でお願いします。",
    "家具の移動は、こちらで済ませておきます。",
    "1点確認させてください。138,000 円に、古い壁紙の処分費は含まれていますか。",
    "",
    "よろしくお願いいたします。",
  ].join("\n");
  const written = await tool("write_reply_draft", { handoff_id, body });
  assert.match(written.text, /下書きを入れました/);
  // 画面の操作役が 3 行目を直した後は、勝手に置き換わらない。
  await until("edited");
  assert.match((await tool("write_reply_draft", { handoff_id, body: "別の文" })).text, /確認しています/);
  assert.equal((await tool("read_mail", { handoff_id: "XXXXXXXX" })).isError, true);
  await client.close();
}

// アプリが送ったメールと、作った予定を確かめる。
await until("done");
const [user, work] = await (await fetch(`${google}/debug`)).json();
if (parts.includes("write")) {
  assert.equal(user.sent.length, 2, "返信と、下書きの試験で送った分");
  const trip = user.threads.find((t) => t.id === "trip");
  assert.deepEqual(trip.messages.map((x) => x.labelIds.includes("TRASH")), [false, true, false], "捨てるのは下書きだけ");
  assert.equal(user.drafts.length, 0);
  const sent = user.threads.find((t) => t.id === "wallpaper").messages.at(-1);
  const text = Buffer.from(sent.payload.parts[0].body.data, "base64url").toString();
  assert.match(text, /家具は前日までに、こちらで動かしておきます。/);
  assert.doesNotMatch(text, /別の文/);
  assert.match(text, /> いつもお世話になっております/);
  assert.match(text, /はな\r?\n電話は夕方に/, "署名が付く");
}
if (parts.includes("calendar")) assert.equal(user.events["hana@example.com"].at(-1).summary, "試験の予定");
if (parts.includes("mail")) {
  assert.ok(user.labels.some(([, name]) => name === "家/学校"));
  assert.equal(work.events[work.email][0].attendees.find((a) => a.self).responseStatus, "accepted");
}
console.log(`アプリの動き（${parts.join("、")}）：OK`);
