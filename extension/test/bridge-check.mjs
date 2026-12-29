// Swift のテストから呼ばれる。src/bridge.mjs だけを使うので npm install は要らない。
import assert from "node:assert/strict";
import { call } from "../src/bridge.mjs";

const r = await call("read_mail", { handoff_id: "GOOD" });
assert.equal(r.mail.messages[0].body, "本文");
assert.equal((await call("write_reply_draft", { handoff_id: "GOOD", body: "長い文".repeat(20_000) })).status, "inserted");
await assert.rejects(call("read_mail", { handoff_id: "BAD" }), /無効/);
