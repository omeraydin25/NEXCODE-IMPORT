import { confirmationBody } from 'ee/integrations/edit/slack_duo_copy';

describe('confirmationBody', () => {
  it('wraps each text in a paragraph, with no bottom margin on the last', () => {
    expect(confirmationBody('One.', 'Two.', 'Three.')).toBe(
      '<p>One.</p><p>Two.</p><p class="gl-mb-0">Three.</p>',
    );
  });

  it('gives a single paragraph no bottom margin', () => {
    expect(confirmationBody('Only.')).toBe('<p class="gl-mb-0">Only.</p>');
  });

  it('leaves escaping to the caller', () => {
    expect(confirmationBody('<b>Bold</b>')).toBe('<p class="gl-mb-0"><b>Bold</b></p>');
  });
});
