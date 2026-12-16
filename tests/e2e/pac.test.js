// The PAC built from a plain domain list: matching on domain boundaries, and rejected input.
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';
import { blockSites, executable, openSites, pacRouter } from './helpers.js';

// A data folder that is never created, so the app can't touch, or move, your real one.
const env = { ...process.env, SITEHOP_DATA_DIR: path.join(os.tmpdir(), `sitehop-pac-test-${process.pid}`) };
const printPAC = (input, choice = blockSites) => spawnSync(executable, ['--print-pac', ...choice], { input, encoding: 'utf8', env });

test('listed domains and their subdomains go to the proxy', () => {
  const result = printPAC('music.example\nvideo.example\n MUSIC.EXAMPLE. \n');
  assert.equal(result.status, 0, result.stderr);
  const route = pacRouter(result.stdout);
  for (const host of ['music.example', 'a.music.example', 'video.example', 'WWW.VIDEO.EXAMPLE.']) {
    assert.equal(route(host), 'PROXY 127.0.0.1:8888', host);
  }
  for (const host of ['example.com', 'video.example.com', 'not-video.example', 'cdn.other.example', '127.0.0.1', 'localhost']) {
    assert.equal(route(host), 'DIRECT', host);
  }
});

test('unless sites are blocked without the VPN, a listed site falls back to the normal connection', () => {
  const result = printPAC('video.example\n', openSites);
  assert.equal(result.status, 0, result.stderr);
  const route = pacRouter(result.stdout);
  for (const host of ['video.example', 'www.video.example']) {
    const [plain, stamped, last, ...rest] = route(host).split('; ');
    assert.equal(plain, 'PROXY 127.0.0.1:8888', 'the plain address comes first');
    assert.match(stamped, /^PROXY t\d+\.localhost:8888$/);
    assert.equal(last, 'DIRECT');
    assert.deepEqual(rest, []);
  }
  assert.equal(route('other.example'), 'DIRECT');
});

test('the second name for the proxy changes every 10 seconds, so a browser tries the VPN again soon', () => {
  const pac = printPAC('video.example\n', openSites).stdout;
  const at = (time) => pacRouter(`Date.now = () => ${time};\n${pac}`)('video.example');
  assert.equal(at(1_000_000), at(1_009_999));
  assert.notEqual(at(1_000_000), at(1_010_000));
});

test('invalid domain lists are rejected', () => {
  for (const invalid of ['https://video.example', '*.video.example', 'example..com', '127.0.0.1', '']) {
    assert.equal(printPAC(invalid).status, 1, invalid);
  }
});
