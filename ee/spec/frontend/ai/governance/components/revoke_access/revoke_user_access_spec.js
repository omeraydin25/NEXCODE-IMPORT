import { GlButton } from '@gitlab/ui';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import RevokeUserAccess from 'ee/ai/governance/components/revoke_access/revoke_user_access.vue';
import RevokeUserAccessModal from 'ee/ai/governance/components/revoke_access/revoke_user_access_modal.vue';

const session = {
  id: 'gid://gitlab/Ai::Governance::Session/1',
  triggeredBy: { id: 'gid://gitlab/User/7', name: 'Bob Jones' },
};
const allGates = {
  glFeatures: { aiGovernanceRevokeUserAccessUi: true, aiGovernanceSessionsApi: true },
  canRevokeUserAccess: true,
};

describe('RevokeUserAccess', () => {
  let wrapper;

  const createComponent = ({ provide = allGates, props = {} } = {}) => {
    wrapper = shallowMountExtended(RevokeUserAccess, {
      propsData: { session, ...props },
      provide,
      stubs: { GlButton },
    });
  };

  const findButton = () => wrapper.findComponentByTestId('revoke-user-access-button');
  const findModal = () => wrapper.findComponent(RevokeUserAccessModal);

  describe('when the action is offered', () => {
    beforeEach(() => {
      createComponent();
    });

    it('shows a secondary danger button', () => {
      expect(findButton().text()).toBe('Revoke user access');
      expect(findButton().props()).toMatchObject({ category: 'secondary', variant: 'danger' });
    });

    it('holds no dialog until the button is clicked', () => {
      expect(findModal().exists()).toBe(false);
    });

    it('opens the dialog for the session when the button is clicked', async () => {
      await findButton().vm.$emit('click');

      expect(findModal().props()).toEqual({ session, visible: true });
    });

    it('closes the dialog when it hides', async () => {
      await findButton().vm.$emit('click');
      await findModal().vm.$emit('hide');

      expect(findModal().props('visible')).toBe(false);
    });

    it('closes the dialog when another session takes its place', async () => {
      await findButton().vm.$emit('click');
      await wrapper.setProps({
        session: { ...session, id: 'gid://gitlab/Ai::Governance::Session/2' },
      });

      expect(findModal().props('visible')).toBe(false);
    });
  });

  describe.each`
    condition                                 | provide                                                                  | props
    ${'the feature flag is off'}              | ${{ ...allGates, glFeatures: { aiGovernanceSessionsApi: true } }}        | ${{}}
    ${'the sessions API is off'}              | ${{ ...allGates, glFeatures: { aiGovernanceRevokeUserAccessUi: true } }} | ${{}}
    ${'the user is not allowed to revoke'}    | ${{ ...allGates, canRevokeUserAccess: false }}                           | ${{}}
    ${'the page does not say who may revoke'} | ${{ glFeatures: allGates.glFeatures }}                                   | ${{}}
    ${'the session has no user'}              | ${allGates}                                                              | ${{ session: { ...session, triggeredBy: null } }}
  `('when $condition', ({ provide, props }) => {
    beforeEach(() => {
      createComponent({ provide, props });
    });

    it('shows neither the button nor the dialog', () => {
      expect(findButton().exists()).toBe(false);
      expect(findModal().exists()).toBe(false);
    });
  });
});
