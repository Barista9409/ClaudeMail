// 動いている ClaudeMail.app に、拡張機能からつなぐ（scripts/check-app.sh から呼ばれる）。
import assert from "node:assert/strict";
import { connect } from "./client.mjs";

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
await new Promise((r) => setTimeout(r, 4000));
assert.match((await tool("write_reply_draft", { handoff_id, body: "別の文" })).text, /確認しています/);
assert.equal((await tool("read_mail", { handoff_id: "XXXXXXXX" })).isError, true);
await client.close();
console.log("アプリと拡張機能の連携：OK");
