import { setHTMLFixture, resetHTMLFixture } from 'helpers/fixtures';
import { initStandardReviewToggle } from 'ee/duo_code_review/init_standard_review_toggle';

describe('initStandardReviewToggle', () => {
  const findCheckbox = () => document.querySelector('.js-duo-code-review-standard-allowed');
  const findLite = () => document.querySelector('.js-duo-code-review-lite-level');
  const findStandard = () => document.querySelector('.js-duo-code-review-standard-level');

  const setUpFixture = ({ allowed = true, level = 'standard' } = {}) => {
    setHTMLFixture(`
      <form>
        <input type="checkbox" class="js-duo-code-review-standard-allowed" ${allowed ? 'checked' : ''} />
        <input type="radio" name="level" value="lite" class="js-duo-code-review-lite-level"
          ${level === 'lite' ? 'checked' : ''} />
        <input type="radio" name="level" value="standard" class="js-duo-code-review-standard-level"
          ${level === 'standard' ? 'checked' : ''} />
      </form>
    `);
  };

  const setAllowed = (checked) => {
    findCheckbox().checked = checked;
    findCheckbox().dispatchEvent(new Event('change'));
  };

  afterEach(() => {
    resetHTMLFixture();
  });

  it('keeps the level options enabled when Standard reviews are allowed', () => {
    setUpFixture();
    initStandardReviewToggle();

    expect(findLite().disabled).toBe(false);
    expect(findStandard().disabled).toBe(false);
    expect(findStandard().checked).toBe(true);
  });

  it('disables the level options on load, without changing the value, when Standard reviews are not allowed', () => {
    setUpFixture({ allowed: false });
    initStandardReviewToggle();

    expect(findLite().disabled).toBe(true);
    expect(findStandard().disabled).toBe(true);
    expect(findStandard().checked).toBe(true);
  });

  it('does not submit the level while Standard reviews are not allowed', () => {
    setUpFixture({ allowed: false });
    initStandardReviewToggle();

    expect(new FormData(document.querySelector('form')).has('level')).toBe(false);
  });

  it('disables the level options when the checkbox is cleared', () => {
    setUpFixture();
    initStandardReviewToggle();

    setAllowed(false);

    expect(findLite().disabled).toBe(true);
    expect(findStandard().disabled).toBe(true);
  });

  it('enables the level options without changing the value when the checkbox is selected', () => {
    setUpFixture({ allowed: false, level: 'lite' });
    initStandardReviewToggle();

    setAllowed(true);

    expect(findLite().disabled).toBe(false);
    expect(findStandard().disabled).toBe(false);
    expect(findLite().checked).toBe(true);
  });

  it('does nothing when the settings are not on the page', () => {
    setHTMLFixture('<form></form>');

    expect(() => initStandardReviewToggle()).not.toThrow();
  });
});
