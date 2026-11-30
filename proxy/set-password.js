// Asks for a password and saves only a salted scrypt hash of it to password.json.
// Also prints a PASSWORD_HASH value you can paste into your host's environment settings.
import { writeFileSync } from "node:fs";
import { scryptSync, randomBytes } from "node:crypto";
import { fileURLToPath } from "node:url";
import path from "node:path";
import readline from "node:readline";

// One shared prompt; what you type is shown as stars.
const rl = readline.createInterface({ input: process.stdin, output: process.stdout, terminal: process.stdin.isTTY });
let muted = false;
rl._writeToOutput = (s) => { if (!muted) rl.output.write(s); else if (s.length === 1 && s !== "\r" && s !== "\n") rl.output.write("*"); };
const lines = [], waiting = [];
rl.on("line", (l) => { const w = waiting.shift(); w ? w(l) : lines.push(l); });
function ask(question) {
  muted = false;
  rl.output.write(question);
  muted = true;
  return new Promise((resolve) => (lines.length ? resolve(lines.shift()) : waiting.push(resolve))).then((a) => { muted = false; rl.output.write("\n"); return a; });
}

const a = await ask("New password: ");
const b = await ask("Type it again: ");
rl.close();
if (a !== b) { console.error("Those didn't match. Nothing was saved."); process.exit(1); }
if (a.length < 8) { console.error("Use at least 8 characters. Nothing was saved."); process.exit(1); }

const salt = randomBytes(16).toString("hex");
const record = { salt, hash: scryptSync(a, salt, 64).toString("hex") };
const file = path.join(path.dirname(fileURLToPath(import.meta.url)), "password.json");
writeFileSync(file, JSON.stringify(record) + "\n", { mode: 0o600 });
console.log("\nSaved to password.json (this file stays on your computer and is not uploaded to GitHub).");
console.log("\nIf you host this online, add this environment variable instead:\n");
console.log("PASSWORD_HASH=" + JSON.stringify(record));
