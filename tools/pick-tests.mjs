// SPDX-FileCopyrightText: 2026 Solarity AI LLC <https://solarityai.com>
// SPDX-License-Identifier: LicenseRef-Solarity-AI-Use
//
// Picks the parts of the CI check `test` (.github/workflows/ci.yml) that a change can reach.
//   node tools/pick-tests.mjs --pull-request                      HEAD is the merge commit of a pull request
//   node tools/pick-tests.mjs --base <commit> [--head <commit>]   what differs between 2 commits
//   node tools/pick-tests.mjs --all                               everything (manual and night runs)
// Everything also runs when a changed file has no row below or the base commit cannot be read. Any other fault ends with an
// error, so the check turns red. Its test: node tests/pick-tests.test.mjs
import { execFileSync } from 'node:child_process';
import { appendFileSync } from 'node:fs';
import { parseArgs } from 'node:util';

// Each part with the test files it runs. The first 6 are the parts of tests/run-tests.ps1; ci.yml has a step for each other one.
export const PARTS = {
  quick: ['tests/run-tests.ps1'], // always: generated files, links, texts, workflows and packaging
  updater: ['tests/widget-release-update-test.ps1'],
  posix: ['tests/run-tests.ps1'],
  updates: ['tests/test-widget-core.ps1'], // only Core's release update checks; `core` has them too
  core: ['tests/test-widget-core.ps1'],
  pantheon: ['tests/test-pantheon.ps1', 'tests/test-pantheon-alerts.ps1', 'tests/test-pantheon-pill.ps1', 'tests/test-pantheon-view.ps1'],
  picker: ['tests/pick-tests.test.mjs'],
  lint: [],
  start: [], // the README's 1-command start
};

// Only the quick checks and the privacy check read these. The macOS and GNOME ports have their own workflows.
const TEXT = /^(docs|site|linux|macos|\.claude|\.github\/(badges|ISSUE_TEMPLATE))\/|^(\.github\/)?[^/]+\.md$|^\.github\/(dependabot|release)\.yml$|^(LICENSE|CITATION\.cff|\.gitignore|\.editorconfig|Install Pantheon widget\.cmd)$/;

// The scripts, each with the parts that load, start or read it, also through another script. No row means every part:
// a workflow, tests/run-tests.ps1, this picker and its test, the lint settings, a lock file, a file nobody put here yet.
const REACH = {
  'pantheon-widget/pantheon-widget.ps1': ['core', 'pantheon', 'start'],
  'pantheon-widget/pantheon-view.ps1': ['core', 'pantheon', 'start'],
  'pantheon-widget/pantheon-alerts.ps1': ['core', 'pantheon', 'start'],
  'pantheon-widget/pantheon-credentials.ps1': ['core', 'pantheon'], // loaded by pantheon-usage.ps1
  'pantheon-widget/pantheon-usage.ps1': ['updates', 'pantheon'], // the updater looks for the version in every script beside it
  'pantheon-widget/install.ps1': ['core'],
  'pantheon-widget/uninstall.ps1': ['core'],
  'pantheon-widget/watchdog.ps1': ['core'],
  'pantheon-widget/widget-release-update.ps1': ['updater', 'updates'],
  'shared/widget-release-update.ps1': ['updater', 'updates'],
  'shared/widget-release-update.sh': ['posix'],
  'shared/WidgetStrip.cs': ['core'],
  'tests/widget-release-update-test.ps1': ['updater'],
  'tests/test-widget-core.ps1': ['core'],
  'tests/test-pantheon.ps1': ['pantheon'],
  'tests/test-pantheon-alerts.ps1': ['pantheon'],
  'tests/test-pantheon-pill.ps1': ['pantheon'],
  'tests/test-pantheon-view.ps1': ['pantheon'],
  'tools/lint.ps1': [],
  'tools/package.ps1': [],
  'tools/privacy-check.sh': [],
  'tools/sync.ps1': [],
  'tools/verify.ps1': [],
};

const all = why => ({ everything: why, parts: Object.keys(PARTS).filter(part => part !== 'updates') });

// The parts for a list of changed paths, and in `everything` the reason when that is all of them.
export function pick(files) {
  if (files.length === 0) return all('no changed file found');
  const reached = new Set(['quick']);
  for (const file of files.filter(name => !TEXT.test(name))) {
    if (!Object.hasOwn(REACH, file)) return all(`${JSON.stringify(file)} can reach every test`);
    for (const part of REACH[file]) reached.add(part);
    if (file.startsWith('tests/')) reached.add('picker'); // it compares the rows with the scripts that the test files name
    if (file.endsWith('.ps1')) reached.add('lint');
  }
  if (reached.has('core')) reached.delete('updates');
  return { everything: '', parts: Object.keys(PARTS).filter(part => reached.has(part)) };
}

export const testFiles = parts => [...new Set(parts.flatMap(part => PARTS[part]))];

const git = (...args) => execFileSync('git', args, { encoding: 'utf8' });

function choose(options) {
  if (options.all) return all('asked for');
  try {
    // Without a second parent HEAD is no merge commit, and the commit before it is not the base of the pull request.
    if (options['pull-request']) git('rev-parse', '--verify', '--quiet', 'HEAD^2');
    const [base, head] = options['pull-request'] ? ['HEAD^1', 'HEAD'] : [options.base, options.head];
    // A renamed file counts as its old and its new path.
    return pick(git('diff', '--name-only', '--no-renames', '-z', base, head, '--').split('\0').filter(Boolean));
  } catch {
    return all('the base commit cannot be read');
  }
}

function main() {
  const { values } = parseArgs({ options: {
    all: { type: 'boolean' }, 'pull-request': { type: 'boolean' }, base: { type: 'string' }, head: { type: 'string', default: 'HEAD' },
  } });
  if ([values.all, values['pull-request'], values.base].filter(Boolean).length !== 1) throw Error('Use 1 of --all, --pull-request and --base <commit>');
  const { everything, parts } = choose(values), files = testFiles(parts), whole = testFiles(Object.keys(PARTS));
  if (everything) console.log(`Everything runs: ${everything}`);
  console.log(`Runs ${files.length} of ${whole.length} test files: ${files.join(', ')}`);
  console.log(`Parts: ${parts.join(', ')}`);
  if (process.env.GITHUB_OUTPUT) {
    const steps = ['picker', 'lint', 'start'];
    appendFileSync(process.env.GITHUB_OUTPUT, [`parts=${parts.filter(part => !steps.includes(part))}`, ...steps.map(step => `${step}=${parts.includes(step)}`), ''].join('\n'));
  }
}

if (/pick-tests\.mjs$/.test(process.argv[1] ?? '')) main();
