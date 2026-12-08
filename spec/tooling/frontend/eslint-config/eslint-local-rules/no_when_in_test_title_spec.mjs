import { RuleTester } from 'eslint';
import {
  noWhenInTestTitle,
  NO_WHEN_IN_TEST_TITLE_MESSAGE,
} from '../../../../../tooling/eslint-config/eslint-local-rules/no_when_in_test_title.mjs';

const ruleTester = new RuleTester({
  languageOptions: {
    ecmaVersion: 2020,
    sourceType: 'module',
  },
});

const errors = [{ message: NO_WHEN_IN_TEST_TITLE_MESSAGE }];

ruleTester.run('no-when-in-test-title', noWhenInTestTitle, {
  valid: [
    "describe('when the user is signed in', () => {});",
    "it('renders the button', () => {});",
    "it('shows whenever-ish text', () => {});",
    // eslint-disable-next-line no-template-curly-in-string
    'it(`renders ${name}`, () => {});',
    'it(title, () => {});',
    "foo('when x', () => {});",
  ],

  invalid: [
    {
      code: "it('renders the button when signed in', () => {});",
      output: "describe('when signed in', () => {\nit('renders the button', () => {});\n});",
      errors,
    },
    {
      code: "it('renders, when signed in', () => {});",
      output: "describe('when signed in', () => {\nit('renders', () => {});\n});",
      errors,
    },
    {
      code: "test('When x, it does y', () => {});",
      output: "describe('when x', () => {\ntest('does y', () => {});\n});",
      errors,
    },
    {
      code: 'it.only("does y When x\'s set", () => {});',
      output: 'describe("when x\'s set", () => {\nit.only("does y", () => {});\n});',
      errors,
    },
    {
      name: 'wraps only the first of two adjacent tests; the next joins it on the following pass',
      code: "it('first when x', () => {});\nit('second when x', () => {});",
      output:
        "describe('when x', () => {\nit('first', () => {});\n});\nit('second when x', () => {});",
      errors: [errors[0], errors[0]],
    },
    {
      code: "describe('when x', () => {\nit('first', () => {});\n});\n// note\nit('second when x', () => {});",
      output:
        "describe('when x', () => {\nit('first', () => {});\n\n// note\nit('second', () => {});\n});",
      errors,
    },
    {
      code: "describe('when x', () => {\nit('first', () => {});\n}); // keep\nit('second when x', () => {});",
      output:
        "describe('when x', () => {\nit('first', () => {});\n\nit('second', () => {});\n}); // keep",
      errors,
    },
    {
      code: "it('updates `cache` when clicked', () => {});",
      output: "describe('when clicked', () => {\nit('updates `cache`', () => {});\n});",
      errors,
    },
    {
      code: 'it(\'shows "Saved" when "done" is clicked\', () => {});',
      output: 'describe(\'when "done" is clicked\', () => {\nit(\'shows "Saved"\', () => {});\n});',
      errors,
    },
    {
      code: "// eslint-disable-next-line no-console\nit.skip('does y when x', () => {});",
      output:
        "describe('when x', () => {\n// eslint-disable-next-line no-console\nit.skip('does y', () => {});\n});",
      errors,
    },
    {
      code: "const v = 1;\ndescribe('when x', () => {\nconst v = 2;\nit('first', () => {});\n});\nit('second when x', () => {});",
      output: null,
      errors,
    },
    { code: "it('renders the avatar (when present)', () => {});", output: null, errors },
    { code: "it('throws only when requested', () => {});", output: null, errors },
    {
      code: "it('applies the prop on mount and when it changes', () => {});",
      output: null,
      errors,
    },
    { code: "it('names who settled it and when', () => {});", output: null, errors },
    { code: "it('shows the timestamp of when it was created', () => {});", output: null, errors },
    {
      code: "describe('when x', () => {\nbeforeEach(() => {});\nit('first', () => {});\n});\nit('second when x', () => {});",
      output: null,
      errors,
    },
    { code: "it('when x', () => {});", output: null, errors },
    { code: "it('does y when x and z when w', () => {});", output: null, errors },
    { code: "it.each([1])('does y when %s', () => {});", output: null, errors },
    // eslint-disable-next-line no-template-curly-in-string
    { code: "it.each`\n  a\n  ${1}\n`('does y when $a', () => {});", output: null, errors },
    // eslint-disable-next-line no-template-curly-in-string
    { code: 'it(`does ${y} when x`, () => {});', output: null, errors },
    { code: "const t = it('does y when x', () => {});", output: null, errors },
    { code: "if (a) it('does y when x', () => {});", output: null, errors },
    { code: "switch (a) { case 1: it('does y when x', () => {}); }", output: null, errors },
    { code: "it('renders when x is true, and has y', () => {});", output: null, errors },
    {
      code: "describe('when x', () => {\nit('first', () => {});\n});\nit('first when x', () => {});",
      output: null,
      errors,
    },
    {
      code: "it('first', () => {});\nit('second when x', () => {});\ndescribe('when x', () => {});",
      output: null,
      errors,
    },
  ],
});
