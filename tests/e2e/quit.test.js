// Starts the app itself, not one of its command-line tools, and quits it: it has to exit normally, not crash or hang.
// The test runs a copy with a bundle identifier of its own, so it never reaches a SiteHop that is already running, or its settings.
import assert from 'node:assert/strict';
import { spawn, spawnSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import test from 'node:test';
import { setTimeout as sleep } from 'node:timers/promises';
import { appBundle, workspace, write } from './helpers.js';

const startTimeout = 30_000;
const quitTimeout = 30_000;

function check(command, args, options) {
  const result = spawnSync(command, args, { encoding: 'utf8', ...options });
  assert.equal(result.status, 0, `${command}: ${result.stderr}`);
  return result.stdout.trim();
}

/** Asks an app to quit the way macOS does, with a quit event. Needs no permission to control other apps. */
function askToQuit(pid) {
  return check('/usr/bin/osascript', ['-l', 'JavaScript', '-e', `
    ObjC.import('AppKit');
    const app = $.NSRunningApplication.runningApplicationWithProcessIdentifier(${pid});
    app.isNil() ? false : app.terminate;`]) === 'true';
}

async function waitFor(what, timeout, condition) {
  const deadline = Date.now() + timeout;
  while (!condition()) {
    assert.ok(Date.now() < deadline, `Timed out waiting for ${what}`);
    await sleep(100);
  }
}

test('the app starts, and exits normally when it is asked to quit', async (t) => {
  const { work, data } = workspace(t);
  const app = path.join(work, 'SiteHop.app');
  const plist = path.join(app, 'Contents', 'Info.plist');
  const identifier = `io.github.psamusev.sitehop.test${process.pid}`;
  // CFFIXED_USER_HOME keeps the copy's saved settings out of ~/Library/Preferences.
  const settings = { SITEHOP_DATA_DIR: data, SITEHOP_DOCKER: path.join(work, 'no-docker'), CFFIXED_USER_HOME: path.join(work, 'home') };
  check('/usr/bin/ditto', [appBundle, app]);
  check('/usr/bin/plutil', ['-replace', 'CFBundleIdentifier', '-string', identifier, plist]);
  // Also in the copy itself: if it crashes, Reopen in the macOS message starts it without this test's environment.
  check('/usr/bin/plutil', ['-insert', 'LSEnvironment', '-json', JSON.stringify(settings), plist]);
  check('/usr/bin/codesign', ['--force', '--sign', '-', app]);

  const executable = path.join(app, 'Contents', 'MacOS', 'SiteHop');
  const env = { ...process.env, ...settings };
  // With a VPN in the list, quitting has a tunnel to stop, and the app stays in the menu bar instead of opening its window.
  write(path.join(work, 'vpn.ovpn'), 'client\nremote 203.0.113.10 1194\n');
  check(executable, ['--import-profile', path.join(work, 'vpn.ovpn'), 'Example'], { env, input: '' });

  const child = spawn(executable, ['-WindowShown', 'YES'], { env, stdio: ['ignore', 'ignore', 'pipe'] });
  let errors = '';
  child.stderr.on('data', (text) => { errors += text; });
  let ended;
  const exit = new Promise((resolve) => {
    child.once('exit', (code, signal) => { ended = { code, signal }; resolve(); });
  });
  t.after(async () => { if (!ended) { child.kill('SIGKILL'); await exit; } });

  const events = path.join(data, 'events.log');
  await waitFor('the app to start', startTimeout, () => {
    assert.equal(ended, undefined, `The app ended before it was asked to quit: ${JSON.stringify(ended)} ${errors}`);
    return fs.existsSync(events) && askToQuit(child.pid);
  });
  await waitFor('the app to quit', quitTimeout, () => ended);
  assert.deepEqual(ended, { code: 0, signal: null }, errors);
});
