// Shared helpers for the end-to-end tests, which run the built app through its command-line options. Each workspace has its own data folder, so tests never touch
// ~/Library/Application Support/SiteHop. No Docker or network needed.
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import vm from 'node:vm';

const minimumNode = 24;
if (Number(process.versions.node.split('.')[0]) < minimumNode) {
  throw new Error(`The tests need Node.js ${minimumNode} or later; this is ${process.version}.`);
}

/** The app's executable: SITEHOP_BIN, or the one build.sh writes. */
const executable = process.env.SITEHOP_BIN
  || path.join(import.meta.dirname, '..', '..', 'bin', 'SiteHop.app', 'Contents', 'MacOS', 'SiteHop');

/** The built app itself. When SITEHOP_BIN is a script that starts the app, SITEHOP_APP says where the app is. */
const appBundle = process.env.SITEHOP_APP || path.resolve(executable, '..', '..', '..');

/** A throwaway folder with a data folder inside, and a runner that points the app at it. */
function workspace(t) {
  const work = fs.mkdtempSync(path.join(os.tmpdir(), 'sitehop-test-'));
  const data = path.join(work, 'data');
  // SITEHOP_DOCKER points at nothing, so no test can reach the developer's real Docker engine.
  const env = { ...process.env, SITEHOP_DATA_DIR: data, SITEHOP_DOCKER: path.join(work, 'no-docker') };
  t.after(() => fs.rmSync(work, { recursive: true, force: true }));
  return {
    work,
    data,
    run: (args, input = '') => spawnSync(executable, args, { input, encoding: 'utf8', env }),
  };
}

function write(file, text) {
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, text);
}

function zip(folder, file) {
  const result = spawnSync('/usr/bin/ditto', ['-c', '-k', folder, file]);
  assert.equal(result.status, 0, String(result.stderr));
}

/** The permission bits of a file or folder, such as "600". */
const mode = (file) => (fs.statSync(file).mode & 0o777).toString(8);

/** Evaluates PAC text and returns a function from a host name to the PAC's answer. */
function pacRouter(text) {
  const sandbox = vm.createContext({});
  vm.runInContext(text, sandbox);
  return (host) => sandbox.FindProxyForURL(`https://${host}/`, host);
}

/** Arguments that set the choice in Settings for one run, whatever is saved on this Mac: what listed sites do when their VPN is off. */
const blockSites = ['-BlockSitesWithoutVPN', 'YES'];
const openSites = ['-BlockSitesWithoutVPN', 'NO'];

/** A profile with certificate files next to it, Windows line endings and an inline block. */
const sampleProfile = [
  'client', 'remote vpn.example.net 443', 'proto tcp', 'auth-user-pass /etc/secret.txt',
  'ca ca.crt', 'cert "certs/client one.crt"', 'key client.key', 'tls-auth ta.key 1',
  '<tls-crypt>', 'inline-secret', '</tls-crypt>', '',
].join('\r\n');
const sampleFiles = ['ca.crt', 'certs/client one.crt', 'client.key', 'ta.key'];
/** Made-up content for a sample file, of the kind its name promises: the import copies only certificates and keys. */
const sampleFile = (name, note = 'data') => {
  const label = name.endsWith('ta.key') ? 'OpenVPN Static key V1' : name.endsWith('.key') ? 'PRIVATE KEY' : 'CERTIFICATE';
  return `# ${note} ${name}\n-----BEGIN ${label}-----\nAAAA\n-----END ${label}-----\n`;
};

export { executable, appBundle, workspace, write, zip, mode, pacRouter, blockSites, openSites, sampleProfile, sampleFiles, sampleFile };
