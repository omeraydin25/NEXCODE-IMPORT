#!/usr/bin/env node

/**
 * Codemod: move "when ..." conditions out of `it`/`test` titles into `describe` blocks.
 *
 *   it('does Y when X', fn)  ->  describe('when X', () => { it('does Y', fn); });
 *
 * The fix is owned by the `local-rules/no-when-in-test-title` ESLint rule
 * (tooling/eslint-config/eslint-local-rules/no_when_in_test_title.mjs); this script drives its
 * autofix in batch and formats touched files with Prettier. Titles the rule cannot split safely
 * are printed as residual sites. Splitting a title renames the test, so the codemod also renames
 * its keys in the spec's `__snapshots__` file.
 * The `fix-when-in-test-titles` skill covers what is left: the residual sites, and moving each
 * test's setup into a `beforeEach`.
 *
 * Usage:
 *   node scripts/frontend/codemods/no_when_in_test_title.mjs --list [paths...]   # dry run
 *   node scripts/frontend/codemods/no_when_in_test_title.mjs [paths...]          # apply
 *
 * Then regenerate the todo list:
 *   node scripts/frontend/generate_eslint_todo_list.mjs local-rules/no-when-in-test-title
 */

import path from 'node:path';
import fs from 'node:fs';
import { ESLint, Linter } from 'eslint';
import { program } from 'commander';
import * as prettier from 'prettier';
import eslintConfig from '../../../eslint.config.mjs';
import {
  TEST_FUNCTIONS,
  getRootName,
} from '../../../tooling/eslint-config/eslint-local-rules/utils/jest_utils.mjs';

const RULE = 'local-rules/no-when-in-test-title';
const ROOT_PATH = path.resolve(import.meta.dirname, '../../../');
const DEFAULT_PATHS = ['./spec/frontend/**/*.js', './ee/spec/frontend/**/*.js'];

/**
 * Strips the repo ESLint config down to the codemod rule only. Configs that
 * turn the rule off (the generated `.eslint_todo` exemption list) are
 * bypassed so that exempted files still get fixed.
 */
function getOverrideConfig() {
  return eslintConfig.map((config) => {
    // Keep global-ignore objects untouched: adding any other key would turn
    // them into scoped configs and drop the global ignores.
    if (config.ignores && !config.files && !config.rules) {
      return config;
    }
    const ruleSeverity = config.rules?.[RULE];
    // With every other rule stripped, all existing eslint-disable comments
    // would be reported as unused and *removed* by the fix pass, so unused
    // directive reporting must stay off.
    const linterOptions = { ...config.linterOptions, reportUnusedDisableDirectives: 'off' };
    if (ruleSeverity && ruleSeverity !== 'off') {
      return { ...config, linterOptions, rules: { [RULE]: ruleSeverity } };
    }
    return { ...config, linterOptions, rules: {} };
  });
}

function formatMessage(filePath, message) {
  return `${path.relative(ROOT_PATH, filePath)}:${message.line}:${message.column}`;
}

/**
 * Applies fixes until nothing changes: ESLint stops after 10 fix passes per file, and each test
 * that joins a sibling `describe` takes one pass. After the first round, only the files fixed in
 * the previous round are linted again. Returns the last results for every file.
 */
async function fixUntilStable({ lintPaths, touched, list }) {
  const eslint = new ESLint({
    overrideConfigFile: true,
    overrideConfig: getOverrideConfig(),
    fix: !list,
    cache: false,
  });
  const results = new Map();
  let pending = lintPaths;
  while (pending.length > 0) {
    // eslint-disable-next-line no-await-in-loop
    const round = await eslint.lintFiles(pending);
    round.forEach((result) => results.set(result.filePath, result));
    const fixed = list ? [] : round.filter((result) => result.output !== undefined);
    // eslint-disable-next-line no-await-in-loop
    await Promise.all(
      fixed.map(async (result) => {
        if (!touched.has(result.filePath)) {
          touched.set(result.filePath, fs.readFileSync(result.filePath, 'utf-8'));
        }
        const prettierConfig = await prettier.resolveConfig(result.filePath);
        const formatted = await prettier.format(result.output, {
          ...prettierConfig,
          filepath: result.filePath,
        });
        fs.writeFileSync(result.filePath, formatted);
      }),
    );
    pending = fixed.map((result) => result.filePath);
  }
  return [...results.values()];
}

/**
 * Lists the full name of every test in source order, as Jest builds it for snapshot keys: the
 * `describe` titles and the test title joined by spaces. Computed titles (template literals,
 * identifiers, `.each`) keep their source text, so `exact` is false: Jest's key differs from it.
 */
function listTestNames(source) {
  const names = [];
  const isExact = (call) =>
    call.arguments[0]?.type === 'Literal' &&
    ['Identifier', 'MemberExpression'].includes(call.callee.type);
  const titleOf = (call, sourceCode) => {
    const title = call.arguments[0];
    return title?.type === 'Literal' ? String(title.value) : sourceCode.getText(title);
  };
  const collector = {
    create(context) {
      return {
        CallExpression(node) {
          const name = getRootName(node.callee);
          if (!TEST_FUNCTIONS.has(name) || !node.arguments[0]) return;
          const parts = [titleOf(node, context.sourceCode)];
          let exact = isExact(node);
          for (let { parent } = node; parent; { parent } = parent) {
            if (parent.type === 'CallExpression' && getRootName(parent.callee) === 'describe') {
              parts.unshift(titleOf(parent, context.sourceCode));
              exact &&= isExact(parent);
            }
          }
          names.push({ name: parts.join(' '), exact });
        },
      };
    },
  };
  const messages = new Linter().verify(source, {
    languageOptions: { ecmaVersion: 'latest', sourceType: 'module' },
    plugins: { codemod: { rules: { names: collector } } },
    rules: { 'codemod/names': 'error' },
  });
  return messages.some((message) => message.fatal) ? null : names;
}

// Jest's escaping for snapshot keys (printBacktickString in jest-snapshot).
const escapeSnapshotKey = (name) => name.replace(/`|\\|\$\{/g, '\\$&');

/**
 * Renaming a test orphans its snapshots, and `jest --ci` then fails on them. The codemod never
 * reorders, adds or removes tests, so old and new names pair up by position. Only keys are
 * renamed, so a real change in snapshot content still fails the specs.
 */
function renameSnapshots(touched) {
  touched.forEach((original, file) => {
    const snapshotFile = path.join(
      path.dirname(file),
      '__snapshots__',
      `${path.basename(file)}.snap`,
    );
    if (!fs.existsSync(snapshotFile)) return;

    const before = listTestNames(original);
    const after = listTestNames(fs.readFileSync(file, 'utf-8'));
    if (!before || !after || before.length !== after.length) {
      console.log(`\nCould not rename snapshots, update them by hand: ${snapshotFile}`);
      return;
    }

    const renames = new Map();
    const computed = [];
    before.forEach(({ name, exact }, index) => {
      const newName = after[index].name;
      if (name === newName) return;
      if (exact) renames.set(escapeSnapshotKey(name), escapeSnapshotKey(newName));
      else computed.push(newName);
    });
    if (computed.length > 0) {
      console.log(
        `\nRenamed tests with computed titles, update their snapshots by hand in ${snapshotFile}:`,
      );
      computed.forEach((name) => console.log(`  ${name}`));
    }
    const snapshots = fs.readFileSync(snapshotFile, 'utf-8');
    const renamed = snapshots.replace(/^exports\[`(.*) (\d+)`\]/gm, (line, key, count) =>
      renames.has(key) ? `exports[\`${renames.get(key)} ${count}\`]` : line,
    );
    if (renamed !== snapshots) {
      fs.writeFileSync(snapshotFile, renamed);
      console.log(`Renamed snapshot keys in ${path.relative(ROOT_PATH, snapshotFile)}`);
    }
  });
}

async function main() {
  program
    .description('Moves "when ..." conditions out of test titles into describe blocks.')
    .option('--list', 'Dry run: print fixable and residual sites without modifying files.')
    .argument('[paths...]', 'Files, directories or globs to transform.')
    .parse(process.argv);

  const options = program.opts();
  const lintPaths = program.args.length > 0 ? program.args : DEFAULT_PATHS;

  // Maps each changed file to its original source, for the snapshot renames.
  const touched = new Map();
  console.log(`Linting ${lintPaths.join(', ')} with ${RULE}...`);
  const results = await fixUntilStable({ lintPaths, touched, list: options.list });

  const fixable = [];
  const residual = [];

  results.forEach((result) => {
    result.messages.forEach((message) => {
      if (message.ruleId !== RULE) {
        return;
      }
      // In fix mode, `messages` only contains what could not be fixed. In
      // list mode, fixable messages carry a `fix` property.
      if (options.list && message.fix) {
        fixable.push(formatMessage(result.filePath, message));
      } else {
        residual.push(formatMessage(result.filePath, message));
      }
    });
  });

  if (options.list) {
    if (fixable.length > 0) {
      console.log(`\n${fixable.length} fixable site(s):`);
      fixable.forEach((site) => console.log(`  ${site}`));
    }
  } else {
    console.log(`\nFixed and formatted ${touched.size} file(s):`);
    touched.forEach((_original, file) => console.log(path.relative(ROOT_PATH, file)));
    renameSnapshots(touched);
  }

  if (residual.length > 0) {
    console.log(`\n${residual.length} residual site(s) this codemod will NOT touch:`);
    residual.forEach((site) => console.log(`  ${site}`));
  } else {
    console.log('\nNo residual sites.');
  }
}

main();
