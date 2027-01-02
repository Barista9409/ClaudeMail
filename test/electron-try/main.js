const { app, BrowserWindow } = require("electron"); const fs = require("fs");
const dir = process.env.TRY_DIR;
app.whenReady().then(async () => {
  const w = new BrowserWindow({ width: 800, height: 600 });
  await w.loadFile("index.html"); w.show(); app.focus({ steal: true });
  setInterval(async () => {
    const f = dir + "/open.json";
    if (fs.existsSync(f)) { const o = JSON.parse(fs.readFileSync(f)); fs.unlinkSync(f); await w.webContents.executeJavaScript(`openChat(${JSON.stringify(o)})`); app.focus({ steal: true }); }
    fs.writeFileSync(dir + "/sent.json", JSON.stringify(await w.webContents.executeJavaScript("sent.concat({box:e.innerText})")));
  }, 200);
});
