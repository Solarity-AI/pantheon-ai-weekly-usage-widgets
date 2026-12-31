// SPDX-FileCopyrightText: 2026 Solarity AI LLC <https://solarityai.com>
// SPDX-License-Identifier: LicenseRef-Solarity-AI-Use
// Checks tools/pick-tests.mjs, which picks the parts of the CI check `test` that a change can reach.
//   node tests/pick-tests.test.mjs
import assert from 'node:assert/strict';
import { execFileSync, spawnSync } from 'node:child_process';
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { after, test } from 'node:test';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { PARTS, pick, testFiles } from '../tools/pick-tests.mjs';

const root = path.dirname(path.dirname(fileURLToPath(import.meta.url)));
const read = file => readFileSync(path.join(root, file), 'utf8');
const temp = mkdtempSync(path.join(tmpdir(), 'pick-tests-'));
after(() => rmSync(temp, { recursive: true, force: true, maxRetries: 5 }));
writeFileSync(path.join(temp, 'gitconfig'), '');

// Scratch repositories, free of the settings and hooks of the PC that runs this.
const env = {
  ...process.env, GIT_CONFIG_GLOBAL: path.join(temp, 'gitconfig'), GIT_CONFIG_NOSYSTEM: '1', GITHUB_OUTPUT: '',
  GIT_AUTHOR_NAME: 'test', GIT_AUTHOR_EMAIL: 'test@example.com', GIT_COMMITTER_NAME: 'test', GIT_COMMITTER_EMAIL: 'test@example.com',
};
const git = (cwd, ...args) => execFileSync('git', args, { cwd, env, encoding: 'utf8', stdio: 'pipe' }).trim();
// Writes the files (null deletes one) and commits them.
function commit(repo, files) {
  for (const [file, text] of Object.entries(files)) {
    if (text === null) { rmSync(path.join(repo, file)); continue; }
    mkdirSync(path.dirname(path.join(repo, file)), { recursive: true });
    writeFileSync(path.join(repo, file), text);
  }
  git(repo, 'add', '-A');
  git(repo, 'commit', '-q', '-m', 'change');
}
function scratch(name, files) {
  const repo = path.join(temp, name);
  mkdirSync(repo);
  git(repo, 'init', '-q', '-b', 'main');
  commit(repo, files);
  return repo;
}
// The picker as CI starts it: its exit code, its text and what it hands to the next steps.
function run(cwd, ...args) {
  const file = path.join(temp, 'output');
  writeFileSync(file, '');
  const { status, stdout } = spawnSync(process.execPath, [path.join(root, 'tools', 'pick-tests.mjs'), ...args], { cwd, env: { ...env, GITHUB_OUTPUT: file }, encoding: 'utf8' });
  return { status, stdout, output: Object.fromEntries(readFileSync(file, 'utf8').split('\n').filter(Boolean).map(line => line.split('='))) };
}
const ALL = { parts: 'quick,updater,posix,core,pantheon', picker: 'true', lint: 'true', start: 'true' };

test('a changed script runs the 1 suite that reads it', () => {
  assert.deepEqual(pick(['pantheon-widget/watchdog.ps1']).parts, ['quick', 'core', 'lint']);
  assert.deepEqual(pick(['shared/widget-release-update.sh']).parts, ['quick', 'posix']);
  assert.deepEqual(pick(['tests/test-pantheon-pill.ps1']).parts, ['quick', 'pantheon', 'picker', 'lint']);
});

test('a changed script runs a test that reaches it only through another program', () => {
  // The Pantheon suite loads pantheon-usage.ps1, and that loads pantheon-credentials.ps1.
  assert.ok(pick(['pantheon-widget/pantheon-credentials.ps1']).parts.includes('pantheon'));
  // Core runs the installer's registration, that starts the updater, and the updater looks for the version in every script beside it.
  assert.deepEqual(pick(['pantheon-widget/pantheon-usage.ps1']).parts, ['quick', 'updates', 'pantheon', 'lint']);
});

test('the parts of all changed files run, and all of Core replaces its release update checks', () => {
  assert.deepEqual(pick(['CHANGELOG.md', 'pantheon-widget/pantheon-usage.ps1', 'pantheon-widget/watchdog.ps1']).parts, ['quick', 'core', 'pantheon', 'lint']);
});

test('the 1-command start runs only for the scripts it loads', () => {
  for (const name of ['widget', 'view', 'alerts']) assert.ok(pick([`pantheon-widget/pantheon-${name}.ps1`]).parts.includes('start'), name);
  for (const name of ['install', 'uninstall', 'watchdog', 'pantheon-usage']) assert.ok(!pick([`pantheon-widget/${name}.ps1`]).parts.includes('start'), name);
});

test('texts and pictures run only the quick checks, which read them', () => {
  assert.deepEqual(pick(['README.md', 'CHANGELOG.md', 'docs/images/pantheon.png', 'site/index.html', '.github/pull_request_template.md', 'LICENSE']).parts, ['quick']);
});

test('a file that every test shares, or that has no row, runs everything', () => {
  for (const file of ['.github/workflows/ci.yml', 'tests/run-tests.ps1', 'tools/pick-tests.mjs', 'PSScriptAnalyzerSettings.psd1', '.gitattributes', 'package-lock.json', 'pantheon-widget/new.ps1', 'constructor']) {
    const { parts, everything } = pick(['README.md', file]);
    assert.deepEqual(parts, ['quick', 'updater', 'posix', 'core', 'pantheon', 'picker', 'lint', 'start'], file);
    assert.match(everything, new RegExp(file.replaceAll('.', '\\.')));
  }
  assert.ok(pick([]).everything, 'a change without a file');
});

test('a deleted or renamed file still runs the tests that used it', () => {
  const repo = scratch('deleted', { 'pantheon-widget/watchdog.ps1': 'a long enough text\n', 'old.txt': 'x\n', 'README.md': 'x\n' });
  commit(repo, { 'pantheon-widget/watchdog.ps1': null });
  assert.deepEqual(run(repo, '--base', 'HEAD~1').output, { parts: 'quick,core', picker: 'false', lint: 'true', start: 'false' });
  commit(repo, { 'pantheon-widget/watchdog.ps1': 'a long enough text\n' });
  commit(repo, { 'pantheon-widget/watchdog.ps1': null, 'docs/watchdog.md': 'a long enough text\n' });
  assert.equal(run(repo, '--base', 'HEAD~1').output.parts, 'quick,core', 'renamed to a text');
  commit(repo, { 'old.txt': null });
  assert.deepEqual(run(repo, '--base', 'HEAD~1').output, ALL, 'a deleted file without a row');
});

test('a pull request is compared with its base, not with its last commit or the work of others', () => {
  const repo = scratch('pull', { 'pantheon-widget/watchdog.ps1': '1\n', 'pantheon-widget/pantheon-view.ps1': '1\n', 'README.md': '1\n' });
  git(repo, 'checkout', '-q', '-b', 'change');
  commit(repo, { 'pantheon-widget/watchdog.ps1': '2\n' });
  commit(repo, { 'README.md': '2\n' });
  git(repo, 'checkout', '-q', 'main');
  commit(repo, { 'pantheon-widget/pantheon-view.ps1': '2\n' });
  git(repo, 'merge', '-q', '--no-ff', '-m', 'merge', 'change');
  const checkout = depth => { const copy = `${repo}-${depth}`; git(temp, 'clone', '-q', '--depth', String(depth), pathToFileURL(repo).href, copy); return copy; };
  const { status, stdout, output } = run(checkout(2), '--pull-request');
  assert.equal(status, 0);
  assert.deepEqual(output, { parts: 'quick,core', picker: 'false', lint: 'true', start: 'false' });
  assert.match(stdout, /Runs 2 of 8 test files/);
  // The base commit is not there: a checkout of 1 commit.
  assert.deepEqual(run(checkout(1), '--pull-request').output, ALL);
});

test('a missing or unreadable base commit runs everything', () => {
  const repo = scratch('base', { 'README.md': '1\n' });
  assert.deepEqual(run(repo, '--base', 'HEAD~1').output, ALL, 'no commit before it');
  assert.deepEqual(run(repo, '--base', '0'.repeat(40)).output, ALL, 'an unknown commit');
  commit(repo, { 'README.md': '2\n' });
  const { status, stdout, output } = run(repo, '--pull-request');
  assert.deepEqual(output, ALL, 'no merge commit, so the commit before it is not the base');
  assert.equal(status, 0);
  assert.match(stdout, /Everything runs: .+\nRuns 8 of 8 test files/);
  assert.deepEqual(run(temp, '--pull-request').output, ALL, 'no repository');
  assert.deepEqual(run(repo, '--all').output, ALL);
});

test('a picker that fails ends with an error and hands out nothing', () => {
  for (const args of [['--pul-request'], ['README.md'], ['--base']]) {
    const { status, output } = run(root, ...args);
    assert.notEqual(status, 0, args.join(' '));
    assert.deepEqual(output, {});
  }
  const { status } = spawnSync(process.execPath, [path.join(root, 'tools', 'pick-tests.mjs'), '--all'], { env: { ...env, GITHUB_OUTPUT: temp }, encoding: 'utf8' });
  assert.notEqual(status, 0, 'an output file that cannot be written');
});

// The table is written by hand: a script that a test file starts to name needs its row before a change of it can run that test.
test('every script that a test file names runs that test file', () => {
  const onlyNamed = ['tests/test-widget-core.ps1 tools/sync.ps1']; // in the text of a failed check
  const scripts = git(root, 'ls-files', '*.ps1', '*.sh', '*.cs').split('\n').filter(file => !/^(linux|macos)\//.test(file));
  const missing = [];
  for (const file of new Set(testFiles(Object.keys(PARTS)))) {
    if (!file.endsWith('.ps1') || file === 'tests/run-tests.ps1') continue;
    for (const [index, line] of read(file).split('\n').entries()) {
      // A comment, or a stand-in that the test writes itself.
      if (/^\s*#|WriteAllText\(\(Join-Path \$\w+ '[\w.-]+'\)/.test(line)) continue;
      for (const script of scripts) {
        if (!line.includes(path.posix.basename(script)) || onlyNamed.includes(`${file} ${script}`)) continue;
        // The part `updates` runs only the release update checks of its file.
        const parts = pick([script]).parts.filter(part => part !== 'updates' || line.includes("Check 'release updates"));
        if (!testFiles(parts).includes(file)) missing.push(`${file}:${index + 1} names ${script}`);
      }
    }
  }
  assert.deepEqual(missing, []);
});

test('ci.yml runs each part that the picker did not rule out, and run-tests.ps1 knows the same parts', () => {
  const ci = read('.github/workflows/ci.yml');
  for (const name of ['picker', 'lint', 'start']) assert.match(ci, new RegExp(`outputs\\.${name} != 'false'`));
  // Without an output (a fault in the picker) a step must run, so no step waits for 'true'.
  assert.doesNotMatch(ci, /steps\.pick\.outputs\.\w+ (==|!= 'true')/);
  const known = read('tests/run-tests.ps1').match(/^\$allParts = (.+?)\r?$/m)[1].match(/\w+/g);
  assert.deepEqual(known, Object.keys(PARTS).filter(part => !['picker', 'lint', 'start'].includes(part)));
});

test('run-tests.ps1 fails on a part it does not know and on no part', { skip: process.platform !== 'win32' && 'needs Windows PowerShell' }, () => {
  for (const parts of ['quick,cores', '']) {
    const { status, stdout } = spawnSync('powershell', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', `& '${path.join(root, 'tests', 'run-tests.ps1')}' -Parts '${parts}'; exit $LASTEXITCODE`], { encoding: 'utf8' });
    assert.equal(status, 1, `"${parts}": ${stdout}`);
    assert.match(stdout, /^FAIL -Parts/m);
  }
});
