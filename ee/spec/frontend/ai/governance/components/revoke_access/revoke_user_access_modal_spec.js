import { GlFormCheckbox, GlFormGroup, GlFormTextarea, GlModal, GlSprintf } from '@gitlab/ui';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import { stubComponent } from 'helpers/stub_component';
import showGlobalToast from '~/vue_shared/plugins/global_toast';
import RevokeUserAccessModal from 'ee/ai/governance/components/revoke_access/revoke_user_access_modal.vue';

jest.mock('~/vue_shared/plugins/global_toast');

const session = {
  id: 'gid://gitlab/Ai::Governance::Session/1',
  triggeredBy: { id: 'gid://gitlab/User/7', name: "Bob O'Brien" },
};

describe('RevokeUserAccessModal', () => {
  let wrapper;
  const focusReason = jest.fn();

  const createComponent = (props = {}) => {
    wrapper = shallowMountExtended(RevokeUserAccessModal, {
      propsData: { session, visible: true, ...props },
      stubs: {
        GlModal: stubComponent(GlModal, { template: '<div><slot></slot></div>' }),
        GlFormGroup: stubComponent(GlFormGroup, {
          template: '<div><slot aria-describedby="feedback-id"></slot></div>',
        }),
        GlFormTextarea: stubComponent(GlFormTextarea, {
          methods: { focus: focusReason },
          template: `<div>
            <slot name="remaining-character-count-text" :count="2"></slot>
            <slot name="character-count-over-limit-text" :count="1"></slot>
          </div>`,
        }),
        GlSprintf,
      },
    });
  };

  const findModal = () => wrapper.findComponent(GlModal);
  const findCheckbox = (type) => wrapper.findComponentByTestId(`credential-type-${type}`);
  const findCredentialTypes = () =>
    wrapper.findComponentByTestId('revoke-user-access-credential-types');
  const findReason = () => wrapper.findComponent(GlFormTextarea);
  const checked = () =>
    wrapper
      .findAllComponents(GlFormCheckbox)
      .wrappers.filter((checkbox) => checkbox.attributes('checked') === 'true')
      .map((checkbox) => checkbox.attributes('data-testid'));
  const check = (type, value = true) => findCheckbox(type).vm.$emit('change', value);

  beforeEach(() => {
    createComponent();
  });

  it('names the user in the title without escaping the name', () => {
    expect(findModal().props('title')).toBe("Revoke user access for Bob O'Brien?");
  });

  describe('when the user has no name', () => {
    beforeEach(() =>
      wrapper.setProps({
        session: {
          ...session,
          triggeredBy: { id: 'gid://gitlab/User/8', name: '', username: 'bob' },
        },
      }),
    );

    it('names the user by username', () => {
      expect(findModal().props('title')).toBe('Revoke user access for bob?');
      expect(wrapper.text()).toContain(
        'This revokes the credentials of bob in every top-level group',
      );
    });
  });

  describe('when the page holds a second dialog', () => {
    let first;

    beforeEach(() => {
      first = wrapper;
      createComponent();
    });

    it('gives each dialog its own IDs', () => {
      expect(findModal().props('modalId')).not.toBe(first.findComponent(GlModal).props('modalId'));
      expect(findReason().props('id')).not.toBe(first.findComponent(GlFormTextarea).props('id'));
    });
  });

  it('labels the reason field', () => {
    expect(wrapper.findAllComponents(GlFormGroup).at(1).props('labelFor')).toBe(
      findReason().props('id'),
    );
  });

  it('passes its visibility to the modal', async () => {
    expect(findModal().props('visible')).toBe(true);

    await wrapper.setProps({ visible: false });

    expect(findModal().props('visible')).toBe(false);
  });

  it('offers an enabled danger confirm button', () => {
    expect(findModal().props('actionPrimary')).toEqual({
      text: 'Revoke user access',
      attributes: { variant: 'danger' },
    });
    expect(findModal().props('actionCancel')).toEqual({ text: 'Cancel' });
  });

  describe('when confirmed', () => {
    const preventDefault = jest.fn();
    const confirm = () => findModal().vm.$emit('primary', { preventDefault });

    describe('with nothing checked', () => {
      beforeEach(() => confirm());

      it('asks for a type of credential, and stays open', () => {
        expect(findCredentialTypes().props()).toMatchObject({
          state: false,
          invalidFeedback: 'Select at least one type of credential.',
        });
        expect(preventDefault).toHaveBeenCalledTimes(1);
        expect(showGlobalToast).not.toHaveBeenCalled();
        expect(wrapper.emitted('hide')).toBeUndefined();
      });

      it('drops the message once a type is checked', async () => {
        await check('SSH_KEY');

        expect(findCredentialTypes().props('state')).toBeNull();
      });

      it('drops the message when the dialog opens again', async () => {
        await wrapper.setProps({ visible: false });
        await wrapper.setProps({ visible: true });

        expect(findCredentialTypes().props('state')).toBeNull();
      });
    });

    describe('with a reason over the limit', () => {
      beforeEach(async () => {
        await check('OAUTH_TOKEN');
        await findReason().vm.$emit('input', 'a'.repeat(501));
        await confirm();
      });

      it('marks the reason, moves focus to it, and stays open', () => {
        expect(findReason().props('state')).toBe(false);
        expect(focusReason).toHaveBeenCalledTimes(1);
        expect(showGlobalToast).not.toHaveBeenCalled();
        expect(wrapper.emitted('hide')).toBeUndefined();
      });
    });

    describe('with nothing checked and a reason over the limit', () => {
      beforeEach(async () => {
        await findReason().vm.$emit('input', 'a'.repeat(501));
        await confirm();
      });

      it('shows both problems at once', () => {
        expect(findCredentialTypes().props('state')).toBe(false);
        expect(findReason().props('state')).toBe(false);
      });
    });

    describe('with a reason at the limit', () => {
      beforeEach(async () => {
        await check('OAUTH_TOKEN');
        await findReason().vm.$emit('input', 'a'.repeat(500));
        await confirm();
      });

      it('starts the revoke, and closes', () => {
        expect(findReason().props('state')).toBeNull();
        expect(focusReason).not.toHaveBeenCalled();
        expect(showGlobalToast).toHaveBeenCalledTimes(1);
        expect(wrapper.emitted('hide')).toHaveLength(1);
      });
    });

    describe('with a type checked', () => {
      beforeEach(async () => {
        await check('OAUTH_TOKEN');
        await confirm();
      });

      it('says the revoke started for the user, without escaping the name', () => {
        expect(showGlobalToast).toHaveBeenCalledTimes(1);
        expect(showGlobalToast).toHaveBeenCalledWith("Revoke started for Bob O'Brien.");
      });

      it('closes', () => {
        expect(wrapper.emitted('hide')).toHaveLength(1);
      });
    });
  });

  it.each([
    "This revokes the credentials of Bob O'Brien in every top-level group, not only in this group or for the agent in this session.",
    'You cannot undo this action. The user can create new credentials afterwards.',
    'The user can still sign in to GitLab.',
  ])('warns: %s', (warning) => {
    expect(wrapper.text()).toContain(warning);
  });

  it('emits hide when the modal closes', () => {
    findModal().vm.$emit('change', false);

    expect(wrapper.emitted('hide')).toHaveLength(1);
  });

  it('says when the modal has finished closing', () => {
    findModal().vm.$emit('hidden');

    expect(wrapper.emitted('hidden')).toHaveLength(1);
  });

  it('does not emit hide when the modal opens', () => {
    findModal().vm.$emit('change', true);

    expect(wrapper.emitted('hide')).toBeUndefined();
  });

  it('shows no validation state before a confirm', () => {
    expect(findCredentialTypes().props('state')).toBeNull();
  });

  it('ties each checkbox to the message of its group', () => {
    expect(
      wrapper
        .findAllComponents(GlFormCheckbox)
        .wrappers.map((checkbox) => checkbox.attributes('aria-describedby')),
    ).toEqual(['feedback-id', 'feedback-id', 'feedback-id', 'feedback-id']);
  });

  describe('credentials to revoke', () => {
    it('offers OAuth tokens, personal access tokens, SSH keys and all, with none checked', () => {
      expect(
        wrapper.findAllComponents(GlFormCheckbox).wrappers.map((c) => c.attributes('data-testid')),
      ).toEqual([
        'credential-type-OAUTH_TOKEN',
        'credential-type-PERSONAL_ACCESS_TOKEN',
        'credential-type-SSH_KEY',
        'credential-type-ALL',
      ]);
      expect(checked()).toEqual([]);
    });

    it('checks several single types together', async () => {
      await check('OAUTH_TOKEN');
      await check('SSH_KEY');

      expect(checked()).toEqual(['credential-type-OAUTH_TOKEN', 'credential-type-SSH_KEY']);
    });

    it('unchecks a type', async () => {
      await check('OAUTH_TOKEN');
      await check('SSH_KEY');
      await check('OAUTH_TOKEN', false);

      expect(checked()).toEqual(['credential-type-SSH_KEY']);
    });

    it('leaves All unchecked when every single type is checked', async () => {
      await check('OAUTH_TOKEN');
      await check('PERSONAL_ACCESS_TOKEN');
      await check('SSH_KEY');

      expect(checked()).toEqual([
        'credential-type-OAUTH_TOKEN',
        'credential-type-PERSONAL_ACCESS_TOKEN',
        'credential-type-SSH_KEY',
      ]);
    });

    it('clears the single types when All is checked', async () => {
      await check('OAUTH_TOKEN');
      await check('ALL');

      expect(checked()).toEqual(['credential-type-ALL']);
    });

    it('clears All when a single type is checked', async () => {
      await check('ALL');
      await check('PERSONAL_ACCESS_TOKEN');

      expect(checked()).toEqual(['credential-type-PERSONAL_ACCESS_TOKEN']);
    });
  });

  it('counts the reason against 500 characters, and lets the user type past them', () => {
    expect(findReason().props()).toMatchObject({ characterCountLimit: 500, state: null });
    expect(findReason().attributes('maxlength')).toBeUndefined();
  });

  it('says how many characters are left, and how many are over the limit', () => {
    expect(findReason().text()).toContain('2 characters remaining.');
    expect(findReason().text()).toContain('1 character over limit.');
  });

  it('starts over each time it opens', async () => {
    await check('ALL');
    await findReason().vm.$emit('input', 'Laptop stolen');
    await wrapper.setProps({ visible: false });
    await wrapper.setProps({ visible: true });

    expect(checked()).toEqual([]);
    expect(findReason().props('value')).toBe('');
  });
});
