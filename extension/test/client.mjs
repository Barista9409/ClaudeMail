// 組み立てた拡張機能を、Claude Desktop と同じ方法（標準入出力）で動かす。
import { fileURLToPath } from "node:url";
import { Client } from "@modelcontextprotocol/sdk/client/index.js";
import { StdioClientTransport } from "@modelcontextprotocol/sdk/client/stdio.js";

export async function connect(dir) {
  const client = new Client({ name: "test", version: "0" });
  await client.connect(
    new StdioClientTransport({
      command: process.execPath,
      args: [fileURLToPath(new URL("../bundle/server/index.cjs", import.meta.url))],
      env: dir ? { ...process.env, CLAUDEMAIL_DIR: dir } : process.env,
    }),
  );
  const tool = async (name, args) => {
    const r = await client.callTool({ name, arguments: args });
    return { isError: !!r.isError, text: r.content.map((c) => c.text).join("\n") };
  };
  return { client, tool };
}
