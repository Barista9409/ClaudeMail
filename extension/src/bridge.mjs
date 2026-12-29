// ClaudeMail 本体との通信。同じ Mac の中の Unix ドメインソケットだけを使う。
import fs from "node:fs";
import net from "node:net";
import os from "node:os";
import path from "node:path";

export function supportDir() {
  return (
    process.env.CLAUDEMAIL_DIR ||
    path.join(os.homedir(), "Library", "Application Support", "ClaudeMail")
  );
}

const NOT_RUNNING = "ClaudeMail が開いていません。ClaudeMail を開いてから、もう一度試すよう利用者に伝えてください。";

export function call(method, params = {}) {
  return new Promise((resolve, reject) => {
    let token;
    try {
      token = fs.readFileSync(path.join(supportDir(), "bridge-token"), "utf8").trim();
    } catch {
      reject(new Error(NOT_RUNNING));
      return;
    }
    const socket = net.createConnection(path.join(supportDir(), "bridge.sock"));
    const chunks = [];
    socket.setTimeout(10_000, () => socket.destroy(new Error("ClaudeMail から返事がありません。")));
    socket.on("connect", () => socket.write(JSON.stringify({ token, method, params }) + "\n"));
    socket.on("data", (c) => chunks.push(c));
    socket.on("error", (e) => {
      reject(["ENOENT", "ECONNREFUSED"].includes(e.code) ? new Error(NOT_RUNNING) : e);
    });
    socket.on("end", () => {
      let reply;
      try {
        reply = JSON.parse(Buffer.concat(chunks).toString("utf8"));
      } catch {
        reject(new Error("ClaudeMail の返事を読めませんでした。"));
        return;
      }
      if (reply.ok) resolve(reply.result);
      else reject(new Error(reply.error || "ClaudeMail でエラーが起きました。"));
    });
  });
}

// アプリの設定画面が「拡張機能が入っている」と分かるようにするための印。
export function leaveMark() {
  try {
    fs.mkdirSync(supportDir(), { recursive: true, mode: 0o700 });
    fs.writeFileSync(path.join(supportDir(), "extension-seen"), new Date().toISOString());
  } catch {
    // 印が残せなくても、連携そのものは動く。
  }
}
