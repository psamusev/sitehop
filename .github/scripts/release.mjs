#!/usr/bin/env node
// Helpers for .github/workflows/release.yml. Plain Node, no dependencies, so each step can be run by hand:
//   release.mjs plist-version <Info.plist>                 print CFBundleShortVersionString
//   release.mjs set-version <Info.plist> <version>         write the version and raise CFBundleVersion by one
//   release.mjs next-version <current> [requested]         print the version to release, or fail
//   release.mjs check-changelog <CHANGELOG.md>             fail unless [Unreleased] has entries
//   release.mjs changelog <CHANGELOG.md> <version> <date>  move [Unreleased] under [<version>] - <date>
import { readFileSync, writeFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

// CHANGELOG.md is read with CRLF line endings turned into LF and written back with LF.
const readText = (file) => readFileSync(file, "utf8").replace(/\r\n/g, "\n");

const SEMVER = /^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)$/;

function fail(message) {
  console.error(`::error::${message}`);
  process.exit(1);
}

const parse = (v) => v.split(".").map(Number);
function greater(a, b) {
  const [x, y] = [parse(a), parse(b)];
  for (let i = 0; i < 3; i++) if (x[i] !== y[i]) return x[i] > y[i];
  return false;
}

export function nextVersion(current, requested) {
  if (!SEMVER.test(current)) fail(`The current version "${current}" is not X.Y.Z.`);
  const version = requested?.trim();
  if (!version) {
    const [major, minor, patch] = parse(current);
    return `${major}.${minor}.${patch + 1}`;
  }
  if (!SEMVER.test(version)) fail(`Version "${version}" is not X.Y.Z (digits only, no leading v, no suffix).`);
  if (!greater(version, current)) fail(`Version ${version} must be greater than the current version ${current}.`);
  return version;
}

// Replaces the two values and nothing else, so the same version gives the same file wherever it is set.
export function withVersion(plist, version) {
  const replace = (text, key, value) => {
    const entry = new RegExp(`(<key>${key}</key>\\s*<string>)([^<]*)(</string>)`);
    if (!entry.test(text)) fail(`No ${key} in Info.plist.`);
    return text.replace(entry, (_, before, old, after) => before + value(old) + after);
  };
  const next = (build) => (/^\d+$/.test(build) ? Number(build) + 1 : fail(`CFBundleVersion "${build}" is not a whole number.`));
  return replace(replace(plist, "CFBundleShortVersionString", () => version), "CFBundleVersion", next);
}

const isEntry = (line) => /^\s*[-*] \S/.test(line);
const isLink = (line) => /^\[[^\]]+\]: /.test(line);

// Locate the [Unreleased] section: its heading line and the line where the next section or the link block starts.
function unreleased(lines) {
  const start = lines.findIndex((l) => /^## \[Unreleased\]\s*$/.test(l));
  if (start < 0) fail("CHANGELOG.md has no '## [Unreleased]' heading.");
  let end = lines.findIndex((l, i) => i > start && (l.startsWith("## ") || isLink(l)));
  if (end < 0) end = lines.length;
  return { start, end };
}

export function hasEntries(text) {
  const lines = text.split("\n");
  const { start, end } = unreleased(lines);
  return lines.slice(start + 1, end).some(isEntry);
}

export function rewriteChangelog(text, version, date) {
  const lines = text.split("\n");
  const { start, end } = unreleased(lines);
  let body = lines.slice(start + 1, end);
  if (!body.some(isEntry)) fail("The [Unreleased] section of CHANGELOG.md has no entries.");
  // Prose before the first "###" (such as "The first public release will be 1.0.0") is a note about the
  // Unreleased section, not an entry; it does not move into the release.
  const firstGroup = body.findIndex((l) => l.startsWith("### "));
  if (firstGroup > 0 && !body.slice(0, firstGroup).some(isEntry)) body = body.slice(firstGroup);
  while (body.length && body[0].trim() === "") body.shift();
  while (body.length && body[body.length - 1].trim() === "") body.pop();

  const tail = lines.slice(end);
  const previous = tail.find((l) => /^## \[\d/.test(l))?.match(/^## \[([^\]]+)\]/)?.[1];

  // Link references, only if the file has an [Unreleased] one: Unreleased compares against the new tag, and
  // the new version links to its comparison with the previous release, or to its release page for the first.
  const linkIndex = tail.findIndex((l) => l.startsWith("[Unreleased]: "));
  if (linkIndex >= 0) {
    const repo = tail[linkIndex].match(/^\[Unreleased\]: (https:\/\/[^/]+\/[^/]+\/[^/]+)/)?.[1];
    if (!repo) fail("Cannot read the repository URL from the [Unreleased] link reference.");
    const range = previous ? `compare/v${previous}...v${version}` : `releases/tag/v${version}`;
    tail.splice(linkIndex, 1, `[Unreleased]: ${repo}/compare/v${version}...HEAD`, `[${version}]: ${repo}/${range}`);
  }
  return [...lines.slice(0, start + 1), "", `## [${version}] - ${date}`, "", ...body, "", ...tail].join("\n");
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const [command, ...args] = process.argv.slice(2);
  switch (command) {
    case "plist-version": {
      const m = readFileSync(args[0], "utf8").match(/<key>CFBundleShortVersionString<\/key>\s*<string>([^<]*)<\/string>/);
      if (!m) fail(`No CFBundleShortVersionString in ${args[0]}.`);
      console.log(m[1]);
      break;
    }
    case "set-version": {
      const [file, version] = args;
      if (!SEMVER.test(version)) fail("Usage: set-version <Info.plist> <X.Y.Z>");
      writeFileSync(file, withVersion(readFileSync(file, "utf8"), version));
      break;
    }
    case "next-version":
      console.log(nextVersion(args[0], args[1]));
      break;
    case "check-changelog":
      if (!hasEntries(readText(args[0]))) fail("The [Unreleased] section of CHANGELOG.md has no entries; nothing to release.");
      break;
    case "changelog": {
      const [file, version, date] = args;
      if (!SEMVER.test(version) || !/^\d{4}-\d{2}-\d{2}$/.test(date)) fail("Usage: changelog <file> <X.Y.Z> <YYYY-MM-DD>");
      writeFileSync(file, rewriteChangelog(readText(file), version, date));
      break;
    }
    default:
      fail("Usage: release.mjs plist-version|set-version|next-version|check-changelog|changelog ...");
  }
}
