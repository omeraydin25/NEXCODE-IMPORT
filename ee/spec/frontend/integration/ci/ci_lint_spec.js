import { editor as monacoEditor } from 'monaco-editor';
import { lastRequestVariables } from 'ee_jest/integration/core/operation_helpers';
import {
  getText,
  waitAndClick,
  waitForAssertion,
  waitForElement,
} from 'ee_jest/integration/helpers/test_helpers';
import { INVALID_CI_CONTENT, VALID_CI_CONTENT } from './handlers';
import {
  findCiLintClearButton,
  findCiLintDryRunCheckbox,
  findCiLintJobParameters,
  findCiLintStatus,
  findCiLintTable,
  findCiLintValidateButton,
  findSourceEditor,
  mountCiLint,
} from './test_setup';

const editorModel = () => monacoEditor.getModels()[0];

const validate = async (content) => {
  editorModel().setValue(content);
  await waitAndClick(findCiLintValidateButton);
  await waitForElement(findCiLintStatus);
};

describe('CI Lint page', () => {
  setupBeforeEach(async () => {
    mountCiLint();

    await waitForElement(findSourceEditor);
  });

  describe('when valid YAML is validated', () => {
    beforeEach(async () => {
      await validate(VALID_CI_CONTENT);
    });

    it('sends the content without dry run', () => {
      expect(lastRequestVariables('CiLint')).toMatchObject({
        content: VALID_CI_CONTENT,
        dryRun: false,
      });
    });

    it('shows that the syntax is correct', () => {
      expect(getText(findCiLintStatus())).toContain('Syntax is correct.');
    });

    it('lists the jobs with their stages', () => {
      expect(findCiLintJobParameters().map((parameter) => getText(parameter))).toEqual([
        'Build Job - job_a',
        'Test Job - job_b',
      ]);
    });

    it('shows the refs each job runs for', () => {
      expect(getText(findCiLintTable())).toContain('Only policy: branches, tags');
    });
  });

  describe('when invalid YAML is validated', () => {
    beforeEach(async () => {
      await validate(INVALID_CI_CONTENT);
    });

    it('shows that the syntax is incorrect', () => {
      expect(getText(findCiLintStatus())).toContain('Syntax is incorrect.');
    });

    it('keeps the YAML in the editor', () => {
      expect(editorModel().getValue()).toBe(INVALID_CI_CONTENT);
    });

    describe('when the editor is cleared', () => {
      beforeEach(async () => {
        await waitAndClick(findCiLintClearButton);
      });

      it('empties the editor', async () => {
        await waitForAssertion(() => {
          expect(editorModel().getValue()).toBe('');
        });
      });
    });
  });

  describe('when dry run is checked', () => {
    beforeEach(async () => {
      await waitAndClick(findCiLintDryRunCheckbox);
      await validate(VALID_CI_CONTENT);
    });

    it('sends the content as a dry run', () => {
      expect(lastRequestVariables('CiLint')).toMatchObject({
        content: VALID_CI_CONTENT,
        dryRun: true,
      });
    });
  });
});
