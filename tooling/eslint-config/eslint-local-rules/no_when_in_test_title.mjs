import { TEST_FUNCTIONS, getRootName } from './utils/jest_utils.mjs';

export const NO_WHEN_IN_TEST_TITLE_MESSAGE =
  'Move the "when ..." condition out of the test title into a `describe` block, and set it up in its `beforeEach`. Run `node scripts/frontend/codemods/no_when_in_test_title.mjs <file>` or the `fix-when-in-test-titles` skill.';

const WHEN = /\bwhen\b/i;

// Drops the quotes and keeps escapes as written.
const getRawTitle = (node, sourceCode) => sourceCode.getText(node).slice(1, -1);

const getTitleText = (node) => {
  if (node?.type === 'Literal' && typeof node.value === 'string') return node.value;
  if (node?.type === 'TemplateLiteral') return node.quasis.map((q) => q.value.cooked).join(' ');
  return null;
};

// "only when", "on mount and when" or "(when present)": splitting there would cut a phrase in half.
const DANGLING_WORD =
  /\b(only|even|just|especially|and|or|but|nor|except|than|not|the|an?|of|to|from|with|for|by|as|at)$/i;
const BRACKETS = { '(': ')', '[': ']', '{': '}' };
const isBalanced = (text) =>
  ['"', '`'].every((quote) => text.split(quote).length % 2 === 1) &&
  Object.entries(BRACKETS).every(
    ([open, close]) => text.split(open).length === text.split(close).length,
  );

/**
 * Splits a raw string title into `{ itTitle, describeTitle }`, or returns null when the split is
 * ambiguous. Works on the raw source so escapes survive untouched.
 *   'does Y when X'      -> it 'does Y', describe 'when X'
 *   'when X, it does Y'  -> it 'does Y', describe 'when X'
 */
const splitTitle = (inner) => {
  const matches = [...inner.matchAll(new RegExp(WHEN.source, 'gi'))];
  if (matches.length !== 1) return null;

  const { index } = matches[0];
  let itTitle;
  let describeTitle;
  if (index > 0) {
    itTitle = inner.slice(0, index).replace(/[\s,]+$/, '');
    describeTitle = inner.slice(index);
    // After a comma, the clause is usually behaviour ("..., and has y"), not part of the condition.
    if (describeTitle.includes(',')) return null;
  } else {
    const comma = inner.indexOf(',');
    if (comma < 0) return null;
    describeTitle = inner.slice(0, comma).trim();
    itTitle = inner
      .slice(comma + 1)
      .trim()
      .replace(/^(it|test)\s+/i, '');
  }
  if (!itTitle || !describeTitle || itTitle.endsWith('\\')) return null;
  if (
    DANGLING_WORD.test(itTitle) ||
    !/^when\s+\S/i.test(describeTitle) ||
    !isBalanced(itTitle) ||
    !isBalanced(describeTitle)
  ) {
    return null;
  }

  return { itTitle, describeTitle: `when${describeTitle.slice(4)}` };
};

const isPlainDescribe = (statement) =>
  statement?.type === 'ExpressionStatement' &&
  statement.expression.type === 'CallExpression' &&
  statement.expression.callee.type === 'Identifier' &&
  statement.expression.callee.name === 'describe' &&
  statement.expression.arguments[0]?.type === 'Literal';

// Returns the fixable split for a test call, or null. `.each` titles carry placeholders that only
// the `it` can fill, so only plain `it(...)` / `it.only(...)` statements qualify.
const getSplit = (node, sourceCode) => {
  const { callee } = node;
  const title = node.arguments[0];
  const plainCallee =
    (callee.type === 'Identifier' ||
      (callee.type === 'MemberExpression' && callee.object.type === 'Identifier')) &&
    TEST_FUNCTIONS.has(getRootName(callee));
  if (!plainCallee || title?.type !== 'Literal' || node.parent.type !== 'ExpressionStatement') {
    return null;
  }
  return splitTitle(getRawTitle(title, sourceCode));
};

// The `describe` title a sibling statement has, or will have once this rule fixes it.
const getGroupTitle = (statement, sourceCode) => {
  if (isPlainDescribe(statement)) {
    return getRawTitle(statement.expression.arguments[0], sourceCode);
  }
  if (statement.type === 'ExpressionStatement' && statement.expression.type === 'CallExpression') {
    return getSplit(statement.expression, sourceCode)?.describeTitle ?? null;
  }
  return null;
};

// Where a statement starts, counting the comments on the lines above it, so an
// `eslint-disable-next-line` stays attached to the test it covers.
const getStart = (statement, sourceCode) => {
  const comments = sourceCode.getCommentsBefore(statement).filter((comment) => {
    const tokenBefore = sourceCode.getTokenBefore(comment);
    return !tokenBefore || tokenBefore.loc.end.line < comment.loc.start.line;
  });
  return comments.length ? comments[0].range[0] : statement.range[0];
};

const isTestStatement = (statement) =>
  statement.type === 'ExpressionStatement' &&
  statement.expression.type === 'CallExpression' &&
  TEST_FUNCTIONS.has(getRootName(statement.expression.callee));

const getFix = (node, sourceCode) => {
  const split = getSplit(node, sourceCode);
  if (!split) return null;

  const title = node.arguments[0];
  const quote = sourceCode.getText(title)[0];
  const newTitle = `${quote}${split.itTitle}${quote}`;
  const statement = node.parent;
  const siblings = statement.parent.body;
  // A braceless `if (x) it(...)` or a `switch` case has no statement list to wrap or merge into.
  if (!Array.isArray(siblings)) return null;
  const position = siblings.indexOf(statement);
  const previous = siblings[position - 1];
  const sameGroup = (sibling) => getGroupTitle(sibling, sourceCode) === split.describeTitle;
  const start = getStart(statement, sourceCode);

  if (previous && sameGroup(previous)) {
    // The previous test gets wrapped first; this one joins its `describe` on the next pass.
    if (!isPlainDescribe(previous)) return null;

    const callback = previous.expression.arguments[1];
    if (callback?.body?.type !== 'BlockStatement') return null;
    // Hooks would run for the moved test, and declarations could shadow names it uses.
    if (!callback.body.body.every((child) => isTestStatement(child))) return null;
    const titleTaken = callback.body.body.some(
      ({ expression }) =>
        expression.arguments[0]?.type === 'Literal' &&
        getRawTitle(expression.arguments[0], sourceCode) === split.itTitle,
    );
    if (titleTaken) return null;

    const moved =
      sourceCode.text.slice(start, title.range[0]) +
      newTitle +
      sourceCode.text.slice(title.range[1], statement.range[1]);
    const closingBrace = callback.body.range[1] - 1;
    // Keep a comment on the previous describe's closing line, like `}); // eslint-disable-line`.
    const trailing = sourceCode
      .getCommentsAfter(previous)
      .find((comment) => comment.loc.start.line === previous.loc.end.line);
    const removeFrom = trailing ? trailing.range[1] : previous.range[1];
    return (fixer) => [
      fixer.insertTextBeforeRange([closingBrace, closingBrace], `\n${moved}\n`),
      fixer.removeRange([removeFrom, statement.range[1]]),
    ];
  }

  // Wrapping here would duplicate a `describe` title elsewhere, and merging would reorder tests.
  const earlier = siblings.slice(0, position);
  const laterDescribes = siblings.slice(position + 1).filter((sibling) => isPlainDescribe(sibling));
  if ([...earlier, ...laterDescribes].some((sibling) => sameGroup(sibling))) return null;

  // Prettier re-indents the wrapped block afterwards.
  return (fixer) => [
    fixer.insertTextBeforeRange(
      [start, start],
      `describe(${quote}${split.describeTitle}${quote}, () => {\n`,
    ),
    fixer.replaceText(title, newTitle),
    fixer.insertTextAfter(statement, '\n});'),
  ];
};

export const noWhenInTestTitle = {
  meta: {
    type: 'suggestion',
    docs: {
      description:
        'disallow "when" conditions in `it`/`test` titles; use a `describe` block instead',
    },
    fixable: 'code',
    schema: [],
  },
  create(context) {
    return {
      CallExpression(node) {
        if (!TEST_FUNCTIONS.has(getRootName(node.callee))) return;

        const title = node.arguments[0];
        const text = getTitleText(title);
        if (text && WHEN.test(text)) {
          context.report({
            node: title,
            message: NO_WHEN_IN_TEST_TITLE_MESSAGE,
            fix: getFix(node, context.sourceCode),
          });
        }
      },
    };
  },
};
