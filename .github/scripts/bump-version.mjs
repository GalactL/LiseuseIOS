#!/usr/bin/env node
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const repoRoot = process.env.LISEUSE_REPO_ROOT
  ? path.resolve(process.env.LISEUSE_REPO_ROOT)
  : path.resolve(__dirname, "..", "..");

const SEMVER_RE = /^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)$/;

const FILES = [
  {
    rel: "project.yml",
    read(text) {
      const m = text.match(/^([ \t]*MARKETING_VERSION:[ \t]*")([^"]+)(")/m);
      if (!m) throw new Error("MARKETING_VERSION not found in project.yml");
      return m[2];
    },
    write(text, version) {
      let replaced = false;
      const out = text.replace(/^([ \t]*MARKETING_VERSION:[ \t]*")([^"]+)(")/m, (_, p1, _old, p3) => {
        replaced = true;
        return `${p1}${version}${p3}`;
      });
      if (!replaced) throw new Error("Failed to update MARKETING_VERSION in project.yml");
      return out;
    }
  },
  {
    rel: "windows/package.json",
    read(text) {
      const v = JSON.parse(text).version;
      if (typeof v !== "string") throw new Error("version not found in windows/package.json");
      return v;
    },
    write(text, version) {
      let replaced = false;
      const out = text.replace(/^([ \t]*"version":[ \t]*")([^"]+)(")/m, (_, p1, _old, p3) => {
        replaced = true;
        return `${p1}${version}${p3}`;
      });
      if (!replaced) throw new Error("Failed to update version in windows/package.json");
      return out;
    }
  },
  {
    rel: "windows/src-tauri/tauri.conf.json",
    read(text) {
      const v = JSON.parse(text).version;
      if (typeof v !== "string") throw new Error("version not found in windows/src-tauri/tauri.conf.json");
      return v;
    },
    write(text, version) {
      let replaced = false;
      const out = text.replace(/^([ \t]*"version":[ \t]*")([^"]+)(")/m, (_, p1, _old, p3) => {
        replaced = true;
        return `${p1}${version}${p3}`;
      });
      if (!replaced) throw new Error("Failed to update version in windows/src-tauri/tauri.conf.json");
      return out;
    }
  },
  {
    rel: "windows/src-tauri/Cargo.toml",
    read(text) {
      const m = text.match(/(name\s*=\s*"liseuse-windows"\r?\nversion\s*=\s*")([^"]+)(")/);
      if (!m) throw new Error("version not found in windows/src-tauri/Cargo.toml");
      return m[2];
    },
    write(text, version) {
      let replaced = false;
      const out = text.replace(
        /(name\s*=\s*"liseuse-windows"\r?\nversion\s*=\s*")([^"]+)(")/,
        (_, p1, _old, p3) => {
          replaced = true;
          return `${p1}${version}${p3}`;
        }
      );
      if (!replaced) throw new Error("Failed to update version in windows/src-tauri/Cargo.toml");
      return out;
    }
  },
  {
    rel: "windows/src-tauri/Cargo.lock",
    read(text) {
      const m = text.match(/(\[\[package\]\]\r?\nname = "liseuse-windows"\r?\nversion = ")([^"]+)(")/);
      if (!m) throw new Error("liseuse-windows version not found in windows/src-tauri/Cargo.lock");
      return m[2];
    },
    write(text, version) {
      let replaced = false;
      const out = text.replace(
        /(\[\[package\]\]\r?\nname = "liseuse-windows"\r?\nversion = ")([^"]+)(")/,
        (_, p1, _old, p3) => {
          replaced = true;
          return `${p1}${version}${p3}`;
        }
      );
      if (!replaced) throw new Error("Failed to update liseuse-windows version in windows/src-tauri/Cargo.lock");
      return out;
    }
  }
];

function readAllVersions() {
  return FILES.map((entry) => {
    const full = path.join(repoRoot, entry.rel);
    const text = fs.readFileSync(full, "utf8");
    return { rel: entry.rel, version: entry.read(text) };
  });
}

function checkVersions(expectedVersion) {
  const found = readAllVersions();
  const unique = new Set(found.map((f) => f.version));
  if (unique.size !== 1) {
    const details = found.map((f) => `  - ${f.rel}: ${f.version}`).join("\n");
    throw new Error(`Version mismatch across manifests:\n${details}`);
  }
  const current = found[0].version;
  if (!SEMVER_RE.test(current)) {
    throw new Error(`Current version is not strict SemVer X.Y.Z: ${current}`);
  }
  if (expectedVersion !== undefined) {
    if (!SEMVER_RE.test(expectedVersion)) {
      throw new Error(`Expected version is not strict SemVer X.Y.Z: ${expectedVersion}`);
    }
    if (current !== expectedVersion) {
      throw new Error(`Manifest version (${current}) does not match expected version (${expectedVersion})`);
    }
  }
  return current;
}

function computeNextVersion(current, spec) {
  if (SEMVER_RE.test(spec)) {
    return spec;
  }
  const match = current.match(SEMVER_RE);
  if (!match) throw new Error(`Invalid current SemVer: ${current}`);
  const major = Number(match[1]);
  const minor = Number(match[2]);
  const patch = Number(match[3]);
  if (spec === "patch") return `${major}.${minor}.${patch + 1}`;
  if (spec === "minor") return `${major}.${minor + 1}.0`;
  if (spec === "major") return `${major + 1}.0.0`;
  throw new Error(`Unsupported version target "${spec}". Use patch, minor, major, or X.Y.Z.`);
}

function writeAllVersions(nextVersion) {
  for (const entry of FILES) {
    const full = path.join(repoRoot, entry.rel);
    const before = fs.readFileSync(full, "utf8");
    const after = entry.write(before, nextVersion);
    if (after !== before) {
      fs.writeFileSync(full, after, "utf8");
    }
  }
}

const [cmd, arg] = process.argv.slice(2);

if (cmd === "check") {
  const current = checkVersions(arg);
  console.log(current);
} else if (cmd === "bump") {
  if (!arg) {
    console.error("Usage: bump-version.mjs bump <patch|minor|major|X.Y.Z>");
    process.exit(1);
  }
  const current = checkVersions();
  const next = computeNextVersion(current, arg);
  writeAllVersions(next);
  checkVersions(next);
  console.log(next);
} else {
  console.error("Usage: bump-version.mjs <check [X.Y.Z] | bump <patch|minor|major|X.Y.Z>>");
  process.exit(1);
}
