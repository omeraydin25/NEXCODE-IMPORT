import applyGitLabUIConfig from '@gitlab/ui/src/config';

jest.mock('@gitlab/ui/src/config');

jest.mock('~/locale', () => ({
  ...jest.requireActual('~/locale'),
  __: (message) => `Translated: ${message}`,
}));

describe('GitLab UI configuration', () => {
  beforeEach(async () => {
    await import('~/commons/gitlab_ui');
  });

  it('registers translations for both dashboard panel information labels', () => {
    expect(applyGitLabUIConfig).toHaveBeenCalledWith(
      expect.objectContaining({
        translations: expect.objectContaining({
          'GlDashboardPanel.titlePopoverLabel': 'Translated: More information',
          'GlDashboardPanel.titlePopoverLabelWithTitle':
            'Translated: More information about %{title}',
        }),
      }),
    );
  });
});
