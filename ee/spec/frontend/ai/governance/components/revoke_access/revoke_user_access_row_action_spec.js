import { GlDisclosureDropdown } from '@gitlab/ui';
import { createMockDirective, getBinding } from 'helpers/vue_mock_directive';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import { stubComponent } from 'helpers/stub_component';
import RevokeUserAccessRowAction from 'ee/ai/governance/components/revoke_access/revoke_user_access_row_action.vue';
import RevokeUserAccessModal from 'ee/ai/governance/components/revoke_access/revoke_user_access_modal.vue';

const session = {
  id: 'gid://gitlab/Ai::Governance::Session/1',
  sessionId: '42',
  triggeredBy: { id: 'gid://gitlab/User/7', name: 'Bob Jones' },
};
const allGates = {
  glFeatures: { aiGovernanceRevokeUserAccessUi: true, aiGovernanceSessionsApi: true },
  canRevokeUserAccess: true,
};

describe('RevokeUserAccessRowAction', () => {
  let wrapper;
  const focusToggle = jest.fn();

  const createComponent = ({ provide = allGates, props = {}, directives } = {}) => {
    wrapper = shallowMountExtended(RevokeUserAccessRowAction, {
      propsData: { session, ...props },
      provide,
      directives,
      stubs: {
        GlDisclosureDropdown: stubComponent(GlDisclosureDropdown, { methods: { focusToggle } }),
      },
    });
  };

  const findMenu = () => wrapper.findComponent(GlDisclosureDropdown);
  const findModal = () => wrapper.findComponent(RevokeUserAccessModal);
  const tooltip = () => getBinding(findMenu().element, 'gl-tooltip').value;
  const chooseRevoke = () => findMenu().props('items')[0].action();

  describe('when the action is offered', () => {
    beforeEach(() => {
      createComponent();
    });

    it('shows an actions menu that a scrolling table cannot clip', () => {
      expect(findMenu().props()).toMatchObject({
        icon: 'ellipsis_v',
        toggleText: 'More actions for session #42',
        textSrOnly: true,
        noCaret: true,
        category: 'tertiary',
        positioningStrategy: 'fixed',
      });
    });

    it('offers one danger item to revoke user access', () => {
      expect(findMenu().props('items')).toEqual([
        {
          text: 'Revoke user access',
          variant: 'danger',
          action: expect.any(Function),
          extraAttrs: { 'data-testid': 'revoke-user-access-row-item' },
        },
      ]);
    });

    it('holds no dialog until the item is chosen', () => {
      expect(findModal().exists()).toBe(false);
    });

    it('opens the dialog for the session when the item is chosen', async () => {
      await chooseRevoke();

      expect(findModal().props()).toEqual({ session, visible: true });
    });

    it('closes the dialog when it hides', async () => {
      await chooseRevoke();
      await findModal().vm.$emit('hide');

      expect(findModal().props('visible')).toBe(false);
    });

    it('returns focus to the menu once the dialog has closed', async () => {
      await chooseRevoke();
      await findModal().vm.$emit('hide');

      expect(focusToggle).not.toHaveBeenCalled();

      await findModal().vm.$emit('hidden');

      expect(focusToggle).toHaveBeenCalledTimes(1);
    });

    it('closes the dialog when the list reuses the row for another session', async () => {
      const other = { ...session, id: 'gid://gitlab/Ai::Governance::Session/2' };
      await chooseRevoke();
      await wrapper.setProps({ session: other });

      expect(findModal().props()).toEqual({ session: other, visible: false });
    });
  });

  describe('tooltip', () => {
    beforeEach(() => {
      createComponent({ directives: { GlTooltip: createMockDirective('gl-tooltip') } });
    });

    it('names the menu in a tooltip', () => {
      expect(tooltip()).toBe('More actions');
    });

    it('goes away while the menu is open, so it does not cover the menu', async () => {
      await findMenu().vm.$emit('shown');

      expect(tooltip()).toBe('');
    });

    it('comes back when the menu closes', async () => {
      await findMenu().vm.$emit('shown');
      await findMenu().vm.$emit('hidden');

      expect(tooltip()).toBe('More actions');
    });
  });

  describe('when the session has no number', () => {
    beforeEach(() => {
      createComponent({ props: { session: { ...session, sessionId: null } } });
    });

    it('names the menu plainly', () => {
      expect(findMenu().props('toggleText')).toBe('More actions');
    });
  });

  describe.each`
    condition                              | provide                                                                  | props
    ${'the feature flag is off'}           | ${{ ...allGates, glFeatures: { aiGovernanceSessionsApi: true } }}        | ${{}}
    ${'the sessions API is off'}           | ${{ ...allGates, glFeatures: { aiGovernanceRevokeUserAccessUi: true } }} | ${{}}
    ${'the user is not allowed to revoke'} | ${{ ...allGates, canRevokeUserAccess: false }}                           | ${{}}
    ${'the session has no user'}           | ${allGates}                                                              | ${{ session: { ...session, triggeredBy: null } }}
  `('when $condition', ({ provide, props }) => {
    beforeEach(() => {
      createComponent({ provide, props });
    });

    it('leaves the cell empty', () => {
      expect(findMenu().exists()).toBe(false);
      expect(wrapper.text()).toBe('');
    });
  });
});
