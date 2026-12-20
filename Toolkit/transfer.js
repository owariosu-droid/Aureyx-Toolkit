// The desktop owns stdin. Closing its pipe revokes the temporary session.
const reader = Deno.stdin.readable.pipeThrough(new TextDecoderStream())
  .getReader();
let input = "";
while (!input.includes("\n")) {
  const { value, done } = await reader.read();
  if (done || input.length > 4000000) Deno.exit(1);
  input += value;
}
const { paths, folder } = JSON.parse(input.split("\n")[0]);
reader.read().then(() => Deno.exit());
const allowed = /\.(mp3|flac|m4a|wav|aac|ogg|opus|aif|aiff|wma)$/i;
const privateIP = (ip) =>
  /^(10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.)/.test(ip);
const sep = Deno.build.os === "windows" ? "\\" : "/";
const inbox = folder + sep + "Wi-Fi Inbox";
const entries = [];
for (const path of paths) {
  if (!allowed.test(path)) continue;
  try {
    const info = await Deno.lstat(path);
    if (info.isFile) {
      entries.push({ path, name: path.split(sep).pop(), size: info.size });
    }
  } catch {}
}
await Deno.mkdir(inbox, { recursive: true });
if (!(await Deno.lstat(inbox)).isDirectory) {
  throw Error("Choose a writable destination.");
}
const base = "/" + crypto.randomUUID().replaceAll("-", "") + "/";
const headers = {
  "Cache-Control": "no-store",
  "Referrer-Policy": "no-referrer",
  "X-Content-Type-Options": "nosniff",
  "Content-Security-Policy":
    "default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'",
};
const reply = (body, status = 200, extra = {}) =>
  new Response(body, { status, headers: { ...headers, ...extra } });
const escape = (s) =>
  s.replaceAll("&", "&amp;").replaceAll("<", "&lt;").replaceAll(">", "&gt;");
const html =
  '<!doctype html><meta charset=utf-8><meta name=viewport content="width=device-width,initial-scale=1"><title>Aureyx • Wi-Fi</title>' +
  "<style>*{box-sizing:border-box}body{background:linear-gradient(145deg,#391428,#110e17 48%) fixed;color:#fff7f8;font:16px/1.5 system-ui;margin:auto;max-width:620px;padding:32px 20px}small{color:#ff9bae;letter-spacing:.14em}h1{font:42px Georgia;margin:10px 0}p,span{color:#d0bfcd}a,label{display:flex;align-items:center;justify-content:space-between;gap:16px;padding:16px;margin:9px 0;border-radius:14px;background:#302632;color:white;text-decoration:none;overflow-wrap:anywhere}span{white-space:nowrap;font-size:13px}label{background:#ffadc1;color:#27101c;cursor:pointer;justify-content:center;font-weight:650}h2{margin-top:36px;font-size:18px}</style>" +
  "<small>AUREYX　/　WI-FI</small><h1>Transfer music</h1><p>Keep Aureyx open on your computer. Use this private link only on trusted Wi-Fi.</p>" +
  '<label>↑　Send audio to computer<input hidden multiple type=file accept="audio/*,.flac,.m4a,.opus,.wma" id=pick></label><p id=statusText role=status>Up to 256 MB per track</p>' +
  "<h2>From computer · " + entries.length + "</h2>" +
  (entries.map((e, i) =>
    '<a download href="track/' + i + '">' + escape(e.name) + "<span>" +
    (e.size / 1048576).toFixed(1) + " MB　↓</span></a>"
  ).join("") || "<p>No tracks shared. You can still send audio above.</p>") +
  '<script>const pick=document.querySelector("#pick"),msg=document.querySelector("#statusText");pick.onchange=async()=>{pick.disabled=true;let n=0;try{for(const f of pick.files){msg.textContent="Sending "+f.name;const r=await fetch("send",{method:"POST",headers:{"X-Aureyx":encodeURIComponent(f.name)},body:f});if(!r.ok)throw Error(await r.text()||"Session ended");n++}msg.textContent="Sent "+n+" to Wi-Fi Inbox"}catch(e){msg.textContent=n+" sent. "+e.message}finally{pick.disabled=false;pick.value=""}}</script>';
let busy = false, remaining = 1024 * 1024 * 1024;
async function handle(req, info, ip) {
  const url = new URL(req.url);
  if (
    !privateIP(info.remoteAddr.hostname) || url.hostname !== ip ||
    !url.pathname.startsWith(base)
  ) return reply("Link unavailable", 404);
  const route = url.pathname.slice(base.length);
  if (req.method === "GET" && route === "") {
    return reply(html, 200, { "Content-Type": "text/html; charset=utf-8" });
  }
  if (req.method === "GET" && /^track\/\d+$/.test(route)) {
    const e = entries[Number(route.slice(6))];
    if (!e || !(await Deno.lstat(e.path)).isFile) {
      return reply("Unavailable", 404);
    }
    const file = await Deno.open(e.path);
    return reply(file.readable, 200, {
      "Content-Type": "application/octet-stream",
      "Content-Disposition": "attachment; filename*=UTF-8''" +
        encodeURIComponent(e.name).replaceAll("'", "%27"),
      "Content-Length": String(file.statSync().size),
    });
  }
  if (
    route !== "send" || req.method !== "POST" ||
    req.headers.get("origin") !== url.origin || !req.headers.has("x-aureyx")
  ) return reply("Request denied", 403);
  const name = decodeURIComponent(req.headers.get("x-aureyx"));
  if (
    !allowed.test(name) || name.length > 160 ||
    /[\\/:*?"<>|\x00-\x1f]/.test(name) ||
    /^[.]|^(con|prn|aux|nul|com\d|lpt\d)\./i.test(name)
  ) return reply("Choose a supported audio file with a simple name.", 400);
  const size = Number(req.headers.get("content-length"));
  if (
    !req.body || !Number.isSafeInteger(size) || size <= 0 ||
    size > Math.min(remaining, 268435456)
  ) return reply("Check size. Limit 256 MB per track, 1 GB per session.", 413);
  if (busy) return reply("Another upload is active.", 409);
  busy = true;
  const dest = inbox + sep + name;
  let created = false;
  try {
    const file = await Deno.open(dest, {
      write: true,
      createNew: true,
      mode: 0o600,
    });
    created = true;
    await req.body.pipeTo(file.writable);
    if ((await Deno.stat(dest)).size !== size) throw Error();
    remaining -= size;
    console.log("FILE " + dest);
    return reply("Saved");
  } catch (e) {
    if (created) await Deno.remove(dest).catch(() => {});
    return reply(
      e instanceof Deno.errors.AlreadyExists
        ? "Name already exists. Rename the track and retry."
        : "Could not save file.",
      409,
    );
  } finally {
    busy = false;
  }
}
const ips = [
  ...new Set(Deno.networkInterfaces().map((i) => i.address).filter(privateIP)),
];
let started = false;
for (const ip of ips) {
  try {
    const server = Deno.serve({
      hostname: ip,
      port: 0,
      onListen() {},
      onError: () => reply("Unavailable", 400),
    }, (r, i) => handle(r, i, ip));
    console.log("URL http://" + ip + ":" + server.addr.port + base);
    started = true;
  } catch {}
}
if (!started) {
  console.log("ERROR Connect to a private IPv4 Wi-Fi network.");
  Deno.exit(1);
}
setTimeout(() => Deno.exit(), 900000);
