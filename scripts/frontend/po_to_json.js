#!/usr/bin/env node

const { execFile } = require('child_process');
const fs = require('fs/promises');
const path = require('path');
const { promisify } = require('util');

const ROOT_PATH = path.resolve(__dirname, '../..');

async function isDir(dirPath) {
  if (!dirPath) {
    return false;
  }
  try {
    const stat = await fs.stat(dirPath);
    return stat.isDirectory();
  } catch (e) {
    return false;
  }
}

/**
 * Returns every message ID the frontend uses, with the extractor that feeds gitlab.pot.
 * `@gitlab/require-valid-i18n-helpers` makes message IDs string literals, so it finds all of them.
 * The extractor doesn't scan jh/, so JH keeps every translated message.
 */
async function extractFrontendMessageIds() {
  // eslint-disable-next-line global-require
  if (require('../../config/helpers/is_jh_env')) return null;

  const { stdout } = await promisify(execFile)(
    process.execPath,
    [path.join(__dirname, 'extract_gettext_all.js'), '--all'],
    { cwd: ROOT_PATH, maxBuffer: 256 * 1024 * 1024 },
  );
  const messageIds = new Set();
  for (const messages of Object.values(JSON.parse(stdout))) {
    // A plural message is `singular\0plural`, and Jed looks it up by the singular.
    for (const [text] of messages) messageIds.add(text.split('\0')[0]);
  }
  return [...messageIds];
}

/**
 * This is the main function which starts multiple workers
 * in order to speed up the po file => app.js
 * locale conversions
 */
async function main({ localeRoot, outputDir, messageIds } = {}) {
  if (!(await isDir(localeRoot))) {
    throw new Error(`Provided localeRoot: '${localeRoot}' doesn't seem to be a folder`);
  }

  if (!(await isDir(outputDir))) {
    throw new Error(`Provided outputDir '${outputDir}' doesn't seem to be a folder`);
  }

  // eslint-disable-next-line global-require
  const glob = require('glob');
  // eslint-disable-next-line global-require
  const { Worker } = require('jest-worker');

  const locales = glob.sync('*/*.po', { cwd: localeRoot });
  const frontendMessageIds =
    messageIds === undefined ? await extractFrontendMessageIds() : messageIds;

  const worker = new Worker(__filename, {
    exposedMethods: ['convertPoFileForLocale'],
    silent: false,
    enableWorkerThreads: true,
  });
  worker.getStdout().pipe(process.stdout);
  worker.getStderr().pipe(process.stderr);

  await Promise.all(
    locales.map((localeFile) => {
      const locale = path.dirname(localeFile);
      return worker.convertPoFileForLocale({
        locale,
        localeFile: path.join(localeRoot, localeFile),
        resultDir: path.join(outputDir, locale),
        messageIds: frontendMessageIds,
      });
    }),
  );

  await worker.end();

  console.log('Done converting all the po files');
}

/**
 * This is the conversion logic for: po => JS object for jed
 *
 * Untranslated messages are dropped, because Jed falls back to the message ID. With
 * `messageIds`, only those messages are kept. The header always stays, so every locale
 * keeps its plural rules.
 */
function convertPoToJed(data, locale, { messageIds = null } = {}) {
  // eslint-disable-next-line global-require
  const { parse } = require('gettext-parser/lib/poparser');
  const DEFAULT_CONTEXT = '';

  const { headers = {}, translations: parsed } = parse(data);

  const translations = Object.values(parsed[DEFAULT_CONTEXT] ?? {}).reduce((acc, entry) => {
    const { msgid, msgstr } = entry;
    const untranslated = msgstr.every((x) => x === '');

    if (msgid !== '' && (untranslated || (messageIds && !messageIds.has(msgid)))) {
      return acc;
    }

    acc[msgid] = msgstr;

    return acc;
  }, {});

  // Do not bother if the file has no actual translations
  if (!Object.keys(translations).length) {
    return { jed: null };
  }

  if (headers['Plural-Forms']) {
    headers.plural_forms = headers['Plural-Forms'];
  }

  // Format required for jed: http://messageformat.github.io/Jed/
  const jed = {
    domain: 'app',
    locale_data: {
      app: {
        ...translations,
        // Ensure that the header data which is attached to a message with id ""
        // is not accidentally overwritten by an empty externalized string
        '': {
          ...headers,
          domain: 'app',
          lang: locale,
        },
      },
    },
  };

  return { jed };
}

/**
 * This is the function which the workers actually execute
 * 1. It reads the po
 * 2. converts it with convertPoToJed
 * 3. writes the file to
 */
async function convertPoFileForLocale({ locale, localeFile, resultDir, messageIds = null }) {
  const poContent = await fs.readFile(localeFile);

  const { jed } = await convertPoToJed(poContent, locale, {
    messageIds: messageIds && new Set(messageIds),
  });

  if (jed === null) {
    console.log(`${locale}: No translations. Skipping creation of app.js`);
    return;
  }

  await fs.mkdir(resultDir, { recursive: true });

  await fs.writeFile(
    path.join(resultDir, 'app.js'),
    `window.translations = ${JSON.stringify(jed)}`,
    'utf8',
  );
  console.log(`Created app.js in ${resultDir}`);
}

/*
 Start the main thread only if we are not part of a worker
 */
if (!process.env.JEST_WORKER_ID) {
  // eslint-disable-next-line global-require
  const { program } = require('commander');

  program
    .option('-l, --locale-root <locale_root>', 'Extract messages from subfolders in this directory')
    .option('-o, --output-dir <output_dir>', 'Write app.js files into subfolders in this directory')
    .parse(process.argv);

  const args = program.opts();

  main(args).catch((e) => {
    console.warn(`Something went wrong: ${e.message}`);
    program.outputHelp();
    process.exitCode = 1;
  });
}

/*
 Expose the function for workers
 */
module.exports = {
  main,
  convertPoToJed,
  convertPoFileForLocale,
  extractFrontendMessageIds,
};
