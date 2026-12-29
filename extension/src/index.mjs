import { McpServer } from "@modelcontextprotocol/sdk/server/mcp.js";
import { StdioServerTransport } from "@modelcontextprotocol/sdk/server/stdio.js";
import { z } from "zod";
import { call, leaveMark } from "./bridge.mjs";
import { contextBlock, mailBlock } from "./format.mjs";

const server = new McpServer(
  { name: "claudemail", version: "0.1.0" },
  {
    instructions:
      "ClaudeMail は利用者のメールアプリです。利用者の言葉に「受け渡し番号」があれば、read_mail でそのメールを読んでください。" +
      "返信の下書きを頼まれたら write_reply_draft で返信欄に入れてください。送信は利用者が行います。",
  },
);

const handoff = z.string().describe("利用者の言葉に書かれた受け渡し番号（例: 7K2QX9MD）");
const text = (t) => ({ type: "text", text: t });
const run = async (fn) => {
  try {
    return { content: await fn() };
  } catch (e) {
    return { isError: true, content: [text(e.message)] };
  }
};

server.registerTool(
  "read_mail",
  {
    title: "渡されたメールを読む",
    description:
      "ClaudeMail で利用者が渡したメール 1 件（やり取り全体）と、返信欄の今の文、利用者の書き方のメモを読む。書き直しを頼まれたときも、先にこれで今の文を読む。",
    inputSchema: { handoff_id: handoff },
    annotations: { readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false },
  },
  ({ handoff_id }) =>
    run(async () => {
      const r = await call("read_mail", { handoff_id });
      const context = contextBlock(r);
      return [text(mailBlock(r.mail)), ...(context ? [text(context)] : [])];
    }),
);

server.registerTool(
  "write_reply_draft",
  {
    title: "返信欄に下書きを入れる",
    description:
      "ClaudeMail の返信欄に、返信の本文を入れる。本文だけを渡す（件名、宛先、元のメールの引用は入れない）。送信はされない。",
    inputSchema: { handoff_id: handoff, body: z.string().min(1).describe("返信の本文。書式なしの文章") },
    annotations: { readOnlyHint: false, destructiveHint: false, idempotentHint: true, openWorldHint: false },
  },
  ({ handoff_id, body }) =>
    run(async () => {
      const r = await call("write_reply_draft", { handoff_id, body });
      return [
        text(
          r.status === "waiting"
            ? "返信欄に利用者の書きかけの文があります。置き換えてよいか、ClaudeMail の画面で利用者に確認しています。"
            : "返信欄に下書きを入れました。まだ送信していません。利用者に、ClaudeMail で確認して送信するよう伝えてください。",
        ),
      ];
    }),
);

leaveMark();
server.connect(new StdioServerTransport()).catch((e) => {
  console.error(e);
  process.exit(1);
});
