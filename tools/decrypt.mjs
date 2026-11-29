#!/usr/bin/env node
// Decrypt Onboarder sync bundles on a computer.
//
//   git clone <your project data repo> data-repo
//   node tools/decrypt.mjs data-repo/onboarder out
//
// Point it at Onboarder's folder in the data repo. Asks for the passphrase
// (or reads ONBOARDER_PASSPHRASE), checks it against <folder>/keyinfo.json,
// then writes each <folder>/items/*.json bundle to
// out/<client>-<exported>/ as summary.md, data.json and ink/*.png.
// Needs Node 20+. No packages.

import { readFileSync, writeFileSync, mkdirSync, readdirSync, existsSync } from "node:fs";
import { join, dirname, normalize, isAbsolute } from "node:path";
import { createInterface } from "node:readline";

const AAD_CHECK = "onboarder/v1/check";
const AAD_BUNDLE = "onboarder/v1/bundle";
const CHECK_TEXT = "onboarder key check";

const enc = new TextEncoder();
const dec = new TextDecoder();
const fromB64 = (s) => Uint8Array.from(Buffer.from(s, "base64"));

async function deriveKey(passphrase, keyinfo) {
  if (keyinfo?.format !== "onboarder" || keyinfo.v !== 1 || keyinfo.kdf !== "pbkdf2-sha256") {
    throw new Error("keyinfo.json isn't an Onboarder keyinfo");
  }
  const base = await crypto.subtle.importKey("raw", enc.encode(passphrase), "PBKDF2", false, ["deriveKey"]);
  return crypto.subtle.deriveKey(
    { name: "PBKDF2", hash: "SHA-256", salt: fromB64(keyinfo.salt), iterations: keyinfo.iterations },
    base, { name: "AES-GCM", length: 256 }, false, ["decrypt"]);
}

async function open(key, env, aad) {
  if (!env || env.v !== 1) return null;
  try {
    const pt = await crypto.subtle.decrypt(
      { name: "AES-GCM", iv: fromB64(env.iv), additionalData: enc.encode(aad), tagLength: 128 },
      key, fromB64(env.ct));
    return dec.decode(pt);
  } catch {
    return null;
  }
}

function askHidden(question) {
  if (process.env.ONBOARDER_PASSPHRASE) return Promise.resolve(process.env.ONBOARDER_PASSPHRASE);
  return new Promise((resolve) => {
    const rl = createInterface({ input: process.stdin, output: process.stdout, terminal: true });
    rl._writeToOutput = (s) => { if (s.includes(question)) rl.output.write(s); };
    rl.question(question, (answer) => { rl.close(); process.stdout.write("\n"); resolve(answer); });
  });
}

// Bundle paths come from the device; never let one escape the output folder.
function safeJoin(root, rel) {
  const n = normalize(rel);
  if (isAbsolute(n) || n.startsWith("..")) throw new Error(`unsafe path in bundle: ${rel}`);
  return join(root, n);
}

async function main() {
  const [repo, out = "onboarder-decrypted"] = process.argv.slice(2);
  if (!repo) {
    console.error("usage: node tools/decrypt.mjs <data-repo>/onboarder [output-folder]");
    process.exit(2);
  }
  const keyinfo = JSON.parse(readFileSync(join(repo, "keyinfo.json"), "utf8"));
  const pass = await askHidden("Passphrase: ");
  const key = await deriveKey(pass, keyinfo);
  if ((await open(key, keyinfo.check, AAD_CHECK)) !== CHECK_TEXT) {
    console.error("That passphrase doesn't match keyinfo.json.");
    process.exit(1);
  }
  const itemsDir = join(repo, "items");
  const items = existsSync(itemsDir) ? readdirSync(itemsDir).filter((f) => f.endsWith(".json")) : [];
  let okCount = 0;
  for (const name of items) {
    const env = JSON.parse(readFileSync(join(itemsDir, name), "utf8"));
    const text = await open(key, env, AAD_BUNDLE);
    if (!text) { console.warn(`skipped ${name}: couldn't decrypt`); continue; }
    const bundle = JSON.parse(text);
    const label = `${bundle.client}-${String(bundle.exported).replace(/[:T]/g, "-")}`.replace(/[^\w.-]/g, "_");
    const folder = join(out, label);
    let planned;
    try {
      planned = Object.entries(bundle.files || {}).map(([rel, b64]) => [safeJoin(folder, rel), b64]);
    } catch (e) {
      console.warn(`skipped ${name}: ${e.message}`);
      continue;
    }
    for (const [dest, b64] of planned) {
      mkdirSync(dirname(dest), { recursive: true });
      writeFileSync(dest, Buffer.from(b64, "base64"));
    }
    console.log(`${name} -> ${folder} (${Object.keys(bundle.files || {}).length} files)`);
    okCount++;
  }
  console.log(`Decrypted ${okCount} of ${items.length} bundle(s).`);
}

main().catch((e) => { console.error(e.message); process.exit(1); });
