#!/usr/bin/env node

const fs = require('node:fs');
const { spawnSync } = require('node:child_process');
const { program } = require('commander');
const { getChangedFiles } = require('./find_jest_predictive_tests');

const IS_CI = Boolean(process.env.CI);

// Reads a list of test file paths, one per line. Blank lines are dropped.
function readFilterFile(path) {
  return fs
    .readFileSync(path, 'utf8')
    .split('\n')
    .map((line) => line.trim())
    .filter((line) => line.length > 0);
}

function parseArgumentsAndEnvironment() {
  program
    .description(`Runs Jest under CI.`)
    .option(
      '--predictive',
      'Only run specs affected by the changes in the merge request. The default is to run all specs.',
    )
    .option(
      '--fixtures',
      'Only run specs which rely on generated fixtures. The default is to only run specs which do not rely on generated fixtures.',
    )
    .option(
      '--coverage',
      "Tell Jest to generate coverage. If not specified, it's enabled only in pipelines that export coverage (GLCI_EXPORT_COVERAGE=true), and never in merge requests, stable or as-if-foss branches, or predictive runs.",
    )
    .option(
      '--filter-file <path>',
      'Restrict the run to the test files listed in this file (one path per line). Used by the per-test coverage child pipeline so each shard runs only the queued specs.',
    )
    .parse(process.argv);
  const options = program.opts();

  if (!IS_CI) {
    console.warn('This script is intended to run in CI only.');
    process.exit(1);
  }

  let changedFiles = [];
  if (options.predictive) {
    changedFiles = getChangedFiles();

    if (!changedFiles || !changedFiles.length) {
      console.warn('No changed files detected; will not run Jest.');
      process.exit(0);
    }
  }

  let filterFiles = [];
  if (options.filterFile) {
    filterFiles = readFilterFile(options.filterFile);

    if (!filterFiles.length) {
      console.warn(`Filter file ${options.filterFile} is empty; will not run Jest.`);
      process.exit(0);
    }
  }

  const coverageBranchExclusions = [
    /^as-if-foss\//,
    /^\d+-\d+-stable(-ee)?$/, // exclude stable branches like 17-10-stable-ee, 18-0-stable-ee, etc.
  ];

  // Enable coverage if it is explicitly requested via --coverage, or if all of:
  // - the pipeline exports coverage (GLCI_EXPORT_COVERAGE is "true"). Coverage makes a
  //   full Jest run much slower and needs far more heap, so pipelines that do not export
  //   it skip it.
  // - not running in a merge request (CI_MERGE_REQUEST_IID is unset)
  // - the current branch is not excluded by coverageBranchExclusions
  // - not running in predictive mode (predictive mode does not support coverage)
  const coverage =
    options.coverage ||
    (process.env.GLCI_EXPORT_COVERAGE === 'true' &&
      !process.env.CI_MERGE_REQUEST_IID &&
      !coverageBranchExclusions.some((rule) => rule.test(process.env.CI_COMMIT_BRANCH)) &&
      !options.predictive);

  return {
    predictive: options.predictive,
    fixtures: options.fixtures,
    coverage,
    nodeIndex: process.env.CI_NODE_INDEX ?? '1',
    nodeTotal: process.env.CI_NODE_TOTAL ?? '1',
    changedFiles,
    filterFiles,
  };
}

function loggedSpawnSync(command, args, options) {
  const env = ['JEST_FIXTURE_JOBS_ONLY']
    .map((name) => `${name}=${options.env[name] ?? ''}`)
    .join(' ');
  const fullCommand = `${env} ${command} ${args.join(' ')}`;
  console.warn(`Running command:\n${fullCommand}`);
  const childProcess = spawnSync(command, args, options);
  const signal = childProcess.signal ? ` (signal ${childProcess.signal})` : '';
  console.warn(`Command ${fullCommand} exited with status ${childProcess.status}${signal}`);
  // spawnSync does not throw when the command cannot start. It sets `error`
  // and leaves the status and the signal null.
  if (childProcess.error) console.error(childProcess.error);
  return childProcess;
}

function runJest({
  predictive,
  fixtures,
  coverage,
  nodeIndex,
  nodeTotal,
  changedFiles,
  filterFiles,
}) {
  const commonArguments = [
    '--config',
    'jest.config.js',
    '--ci',
    `--shard=${nodeIndex}/${nodeTotal}`,
    '--logHeapUsage',
    '--testLocationInResults',
  ];

  const sequencerArguments = ['--testSequencer', './scripts/frontend/fixture_ci_sequencer.js'];

  const predictiveArguments = predictive
    ? ['--passWithNoTests', '--findRelatedTests', ...changedFiles]
    : [];

  const coverageArguments = coverage ? ['--coverage'] : [];

  // Pass the filter-file's test paths as positional arguments. Jest treats
  // positional args as test path patterns (regex), but our paths only contain
  // /, _, alphanumerics, and dots, none of which conflict with the regex
  // interpretation in practice (dots match themselves as well as any char).
  // Combined with --shard, each parallel instance runs its slice of the list.
  // --passWithNoTests: the fixture/non-fixture partition in the sequencer can
  // legitimately filter every queued spec out of one of the two passes.
  const filterArguments =
    filterFiles && filterFiles.length ? ['--passWithNoTests', ...filterFiles] : [];

  const childProcess = loggedSpawnSync(
    'node_modules/.bin/jest',
    [
      ...commonArguments,
      ...sequencerArguments,
      ...predictiveArguments,
      ...coverageArguments,
      ...filterArguments,
    ],
    {
      stdio: 'inherit',
      env: {
        ...process.env,
        ...(fixtures ? { JEST_FIXTURE_JOBS_ONLY: '1' } : {}),
      },
    },
  );

  return childProcess;
}

function main() {
  const config = parseArgumentsAndEnvironment();
  const childProcess = runJest(config);
  // The status is null when Jest was killed by a signal (for example, when it
  // runs out of memory) or could not start. Fail the job in that case, because
  // `process.exitCode = null` would exit with 0.
  return childProcess.status ?? 1;
}

try {
  process.exitCode = main();
} catch (error) {
  process.exitCode = 1;
  console.error(error);
}
