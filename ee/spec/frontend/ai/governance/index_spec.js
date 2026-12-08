import { setHTMLFixture, resetHTMLFixture } from 'helpers/fixtures';
import { initVueApp } from '~/lib/utils/vue3compat/init_vue_app';
import { initGovernanceApp } from 'ee/ai/governance';
import GovernanceApp from 'ee/ai/governance/components/governance_app.vue';

jest.mock('~/lib/utils/vue3compat/init_vue_app', () => ({
  initVueApp: jest.fn(() => ({ mockApp: true })),
}));

describe('AI Governance index', () => {
  const mountWith = (attributes = '') => {
    setHTMLFixture(`<div id="js-governance" data-group-full-path="acme" ${attributes}></div>`);

    return initGovernanceApp();
  };
  const provided = () => initVueApp.mock.calls[0][0].provide;

  afterEach(() => {
    resetHTMLFixture();
  });

  it('does not mount without its element', () => {
    expect(initGovernanceApp()).toBe(false);
    expect(initVueApp).not.toHaveBeenCalled();
  });

  it('mounts the governance app', () => {
    expect(mountWith()).toEqual({ mockApp: true });
    expect(initVueApp.mock.calls[0][0].component).toBe(GovernanceApp);
    expect(provided().groupFullPath).toBe('acme');
  });

  it.each`
    attributes                               | canRevokeUserAccess
    ${'data-can-revoke-user-access="true"'}  | ${true}
    ${'data-can-revoke-user-access="false"'} | ${false}
    ${''}                                    | ${false}
  `(
    'provides canRevokeUserAccess as $canRevokeUserAccess for "$attributes"',
    ({ attributes, canRevokeUserAccess }) => {
      mountWith(attributes);

      expect(provided().canRevokeUserAccess).toBe(canRevokeUserAccess);
    },
  );
});
