// Elsewhere personal proxy server.
// - Everything is locked behind one password (checked here on the server).
// - Serves the Elsewhere start page at "/".
// - Runs the Ultraviolet proxy engine at "/uv/service/…", with traffic tunneled over "/wisp/".
import { createServer } from "node:http";
import { readFileSync, existsSync } from "node:fs";
import { scryptSync, randomBytes, timingSafeEqual } from "node:crypto";
import { fileURLToPath } from "node:url";
import path from "node:path";
import express from "express";
import { server as wisp, logging } from "@mercuryworkshop/wisp-js/server";

const here = path.dirname(fileURLToPath(import.meta.url));
const pkgDir = (name) => path.join(here, "node_modules", name);
const PORT = Number(process.env.PORT) || 8080;
// "--local" (or HOST=127.0.0.1) keeps it reachable only from this computer: Caddy or Tailscale sits in front.
const HOST = process.env.HOST || (process.argv.includes("--local") ? "127.0.0.1" : "0.0.0.0");
const SESSION_DAYS = 30;

// ---------- password ----------
// Either `npm run set-password` (writes password.json) or a PASSWORD / PASSWORD_HASH environment variable.
function loadPassword() {
  if (process.env.PASSWORD_HASH) return JSON.parse(process.env.PASSWORD_HASH);
  if (existsSync(path.join(here, "password.json"))) return JSON.parse(readFileSync(path.join(here, "password.json"), "utf8"));
  if (process.env.PASSWORD) {
    const salt = randomBytes(16).toString("hex");
    return { salt, hash: scryptSync(process.env.PASSWORD, salt, 64).toString("hex") };
  }
  console.error("\nNo password is set. Run:  npm run set-password\n(or set a PASSWORD environment variable on your host)\n");
  process.exit(1);
}
const pw = loadPassword();
function passwordMatches(input) {
  const got = scryptSync(String(input ?? ""), pw.salt, 64);
  const want = Buffer.from(pw.hash, "hex");
  return got.length === want.length && timingSafeEqual(got, want);
}

// ---------- sessions (kept in memory; restarting the server logs you out) ----------
const sessions = new Map(); // token -> expiry time
function newSession() {
  const token = randomBytes(32).toString("hex");
  sessions.set(token, Date.now() + SESSION_DAYS * 864e5);
  return token;
}
function cookieToken(req) {
  const m = /(?:^|;\s*)ew_session=([a-f0-9]{64})/.exec(req.headers.cookie || "");
  return m ? m[1] : null;
}
function isLoggedIn(req) {
  const t = cookieToken(req);
  const exp = t && sessions.get(t);
  if (!exp) return false;
  if (exp < Date.now()) { sessions.delete(t); return false; }
  return true;
}

// ---------- login rate limit: 5 wrong tries -> wait, doubling each time ----------
const attempts = new Map(); // ip -> { fails, until }
function loginBlockedFor(ip) {
  const a = attempts.get(ip);
  return a && a.until > Date.now() ? Math.ceil((a.until - Date.now()) / 1000) : 0;
}
function recordFail(ip) {
  const a = attempts.get(ip) || { fails: 0, until: 0, strikes: 0 };
  a.fails++;
  if (a.fails >= 5) { a.strikes++; a.fails = 0; a.until = Date.now() + 30_000 * 2 ** (a.strikes - 1); }
  attempts.set(ip, a);
}

// ---------- app ----------
const app = express();
// Trust exactly one proxy hop (Caddy on a VPS, or the host's load balancer), so HTTPS is detected
// and visitors can't fake their IP address to dodge the wrong-password lockout.
app.set("trust proxy", 1);
app.disable("x-powered-by");
app.use((req, res, next) => { res.setHeader("Referrer-Policy", "no-referrer"); next(); });

const page = (name) => path.join(here, "public", name);

app.get("/login", (req, res) => (isLoggedIn(req) ? res.redirect("/") : res.sendFile(page("login.html"))));
app.post("/login", express.urlencoded({ extended: false, limit: "2kb" }), (req, res) => {
  const ip = req.ip;
  const wait = loginBlockedFor(ip);
  if (wait) return res.redirect(`/login?wait=${wait}`);
  if (!passwordMatches(req.body?.password)) { recordFail(ip); return res.redirect("/login?wrong=1"); }
  attempts.delete(ip);
  const secure = req.secure ? "; Secure" : "";
  res.setHeader("Set-Cookie", `ew_session=${newSession()}; Path=/; HttpOnly; SameSite=Strict; Max-Age=${SESSION_DAYS * 86400}${secure}`);
  res.redirect("/");
});
app.post("/logout", (req, res) => {
  const t = cookieToken(req);
  if (t) sessions.delete(t);
  res.setHeader("Set-Cookie", "ew_session=; Path=/; HttpOnly; SameSite=Strict; Max-Age=0");
  res.redirect("/login");
});

// Everything below needs a login.
app.use((req, res, next) => {
  if (isLoggedIn(req)) return next();
  if (req.method === "GET" && req.accepts("html") && !req.path.startsWith("/uv/") && !req.path.startsWith("/api/"))
    return res.redirect("/login");
  res.status(401).send("Not logged in");
});

app.get("/api/session", (req, res) => res.json({ server: true, proxy: true }));
app.get("/", (req, res) => res.sendFile(path.join(here, "..", "index.html")));
app.get("/go", (req, res) => res.sendFile(page("go.html")));
app.get("/uv/uv.config.js", (req, res) => res.sendFile(page("uv.config.js")));
app.get("/uv/sw.js", (req, res) => res.sendFile(page("sw.js")));
app.use("/uv/", express.static(path.join(pkgDir("@titaniumnetwork-dev/ultraviolet"), "dist")));
app.use("/epoxy/", express.static(path.join(pkgDir("@mercuryworkshop/epoxy-transport"), "dist")));
app.use("/baremux/", express.static(path.join(pkgDir("@mercuryworkshop/bare-mux"), "dist")));
app.use((req, res) => res.status(404).send("Not found"));

// ---------- proxy tunnel ----------
logging.set_level(logging.WARN);
wisp.options.allow_private_ips = false;   // never reach into the host's own network
wisp.options.allow_loopback_ips = process.env.ALLOW_LOCALHOST === "1"; // only for local testing
wisp.options.allow_udp_streams = false;

const server = createServer(app);
server.on("upgrade", (req, socket, head) => {
  if (!req.url.startsWith("/wisp/") || !isLoggedIn(req)) {
    socket.end("HTTP/1.1 401 Unauthorized\r\n\r\n");
    return;
  }
  wisp.routeRequest(req, socket, head);
});
server.listen(PORT, HOST, () => console.log(`Elsewhere proxy is running on ${HOST}:${PORT}`));
