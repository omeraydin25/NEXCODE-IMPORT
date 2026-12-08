import { GlDisclosureDropdown, GlLink, GlSprintf, GlToggle } from '@gitlab/ui';
import { nextTick } from 'vue';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import { createMockDirective, getBinding } from 'helpers/vue_mock_directive';
import PromptInputActions from 'ee/ai/duo_agentic_chat/components/prompt_input_actions.vue';

describe('PromptInputActions', () => {
  let wrapper;

  const createComponent = ({
    propsData = {},
    glFeatures = {},
    webSearchAllowedForGroup = true,
    webSearchRequestable = true,
    fileAttachmentsAllowed = true,
    sessionAllowed = null,
    stubs = {},
  } = {}) => {
    wrapper = shallowMountExtended(PromptInputActions, {
      propsData,
      stubs,
      provide: {
        glFeatures,
        webSearchAllowedForGroup,
        webSearchRequestable,
        fileAttachmentsAllowed,
        fileAttachmentsSession: { allowed: sessionAllowed },
      },
      directives: { GlTooltip: createMockDirective('gl-tooltip') },
    });
  };

  // Mounts without providing the group grant at all, to exercise the inject default.
  const createComponentWithoutGroupGrant = ({ glFeatures = {} } = {}) => {
    wrapper = shallowMountExtended(PromptInputActions, {
      provide: { glFeatures },
    });
  };

  const findDropdown = () => wrapper.findComponent(GlDisclosureDropdown);
  const findWebSearchToggle = () => wrapper.findComponent(GlToggle);
  const findWebSearchItem = () => wrapper.findComponentByTestId('web-search-item');
  const findAttachImageItem = () => wrapper.findComponentByTestId('attach-image-item');
  const findGoalItem = () => wrapper.findComponentByTestId('goal-item');

  const webSearchOn = { dapWebSearch: true };
  const attachmentsOn = { dapWebChatFileAttachments: true };

  describe('visibility', () => {
    it.each`
      dapWebSearch | dapWebChatFileAttachments | goalAvailable | exists
      ${false}     | ${false}                  | ${false}      | ${false}
      ${true}      | ${false}                  | ${false}      | ${true}
      ${false}     | ${true}                   | ${false}      | ${true}
      ${false}     | ${false}                  | ${true}       | ${true}
      ${true}      | ${true}                   | ${true}       | ${true}
    `(
      'renders the dropdown: $exists (web search: $dapWebSearch, attachments: $dapWebChatFileAttachments, goal: $goalAvailable)',
      ({ dapWebSearch, dapWebChatFileAttachments, goalAvailable, exists }) => {
        createComponent({
          glFeatures: { dapWebSearch, dapWebChatFileAttachments },
          propsData: { goalAvailable },
        });

        expect(findDropdown().exists()).toBe(exists);
      },
    );

    it('hides the web search item when only the goal row is available', () => {
      createComponent({ propsData: { goalAvailable: true } });

      expect(findWebSearchItem().exists()).toBe(false);
    });

    it('hides the web search item when only attachments are enabled', () => {
      createComponent({ glFeatures: attachmentsOn });

      expect(findWebSearchItem().exists()).toBe(false);
    });

    it('renders the dropdown without a caret', () => {
      createComponent({ glFeatures: webSearchOn });

      expect(findDropdown().props('noCaret')).toBe(true);
    });

    it.each`
      dapWebSearch | webSearchAllowedForGroup | shouldRender
      ${true}      | ${true}                  | ${true}
      ${true}      | ${false}                 | ${false}
      ${false}     | ${true}                  | ${false}
      ${false}     | ${false}                 | ${false}
    `(
      'renders the dropdown as $shouldRender when the flag is $dapWebSearch and the group allows it $webSearchAllowedForGroup',
      ({ dapWebSearch, webSearchAllowedForGroup, shouldRender }) => {
        createComponent({ glFeatures: { dapWebSearch }, webSearchAllowedForGroup });

        expect(findDropdown().exists()).toBe(shouldRender);
      },
    );

    it('renders nothing when the group grant is not provided at all', () => {
      createComponentWithoutGroupGrant({ glFeatures: webSearchOn });

      expect(findDropdown().exists()).toBe(false);
    });
  });

  describe('toggle label', () => {
    const findTooltip = () => getBinding(findDropdown().element, 'gl-tooltip');

    it('uses the same text for the accessible name and the tooltip', () => {
      createComponent({ glFeatures: webSearchOn });

      expect(findDropdown().props('toggleText')).toBe('Add or enable');
      expect(findDropdown().props('textSrOnly')).toBe(true);
      expect(findTooltip().value).toBe('Add or enable');
    });

    it('hides the tooltip while the menu is open and restores it once closed', async () => {
      createComponent({ glFeatures: webSearchOn });

      findDropdown().vm.$emit('shown');
      await nextTick();

      expect(findTooltip().value).toBe('');

      findDropdown().vm.$emit('hidden');
      await nextTick();

      expect(findTooltip().value).toBe('Add or enable');
    });
  });

  describe('attach image action', () => {
    it('is not offered when dapWebChatFileAttachments is disabled', () => {
      createComponent({ glFeatures: webSearchOn });

      expect(findAttachImageItem().exists()).toBe(false);
    });

    describe('when file attachments are not allowed', () => {
      beforeEach(() => {
        createComponent({ glFeatures: attachmentsOn, fileAttachmentsAllowed: false });
      });

      it('is not offered', () => {
        expect(findAttachImageItem().exists()).toBe(false);
      });
    });

    describe('when the mount does not provide the setting', () => {
      beforeEach(() => {
        createComponentWithoutGroupGrant({ glFeatures: attachmentsOn });
      });

      it('is not offered', () => {
        expect(findAttachImageItem().exists()).toBe(false);
      });
    });

    describe.each`
      glFeatures       | sessionAllowed | offered
      ${attachmentsOn} | ${false}       | ${false}
      ${webSearchOn}   | ${true}        | ${true}
    `(
      'when the open session allows attachments: $sessionAllowed',
      ({ glFeatures, sessionAllowed, offered }) => {
        beforeEach(() => {
          createComponent({ glFeatures, sessionAllowed });
        });

        it(`is offered: ${offered}`, () => {
          expect(findAttachImageItem().exists()).toBe(offered);
        });
      },
    );

    it.each([true, false])(
      'is offered regardless of the web search flag (dapWebSearch: %p)',
      (dapWebSearch) => {
        createComponent({ glFeatures: { ...attachmentsOn, dapWebSearch } });

        expect(findAttachImageItem().exists()).toBe(true);
      },
    );

    it('names the action and its icon', () => {
      createComponent({ glFeatures: attachmentsOn });

      expect(findAttachImageItem().props('item')).toEqual({
        text: 'Attach image',
        icon: 'paperclip',
      });
    });

    it('explains the accepted formats and size limit in a tooltip beside the item', () => {
      createComponent({ glFeatures: attachmentsOn });

      expect(getBinding(findAttachImageItem().element, 'gl-tooltip').value).toMatchObject({
        title: 'Supported formats: .png, .jpg, .jpeg, .webp\n\nFile limit: 2.00 MiB',
        placement: 'left',
      });
    });

    it('emits attach-files when activated', () => {
      createComponent({ glFeatures: attachmentsOn });

      findAttachImageItem().vm.$emit('action');

      expect(wrapper.emitted('attach-files')).toEqual([[]]);
    });

    // The menu does not auto-close, so that the web search toggle stays put when
    // tapped. This item has to close it, or it sits behind the file dialog.
    it('closes the menu', () => {
      createComponent({ glFeatures: attachmentsOn });
      const close = jest.fn();
      wrapper.vm.$refs.dropdown.close = close;

      findAttachImageItem().vm.$emit('action');

      expect(close).toHaveBeenCalled();
    });
  });

  describe('web search toggle', () => {
    it.each([true, false])(
      'reflects the webSearchEnabled prop (%s) as the toggle value',
      (value) => {
        createComponent({ glFeatures: webSearchOn, propsData: { webSearchEnabled: value } });

        expect(findWebSearchToggle().props('value')).toBe(value);
      },
    );

    it('gives the toggle an accessible label', () => {
      createComponent({ glFeatures: webSearchOn });

      expect(findWebSearchToggle().props('label')).toBe('Web search');
    });

    it.each`
      webSearchEnabled | expected
      ${false}         | ${true}
      ${true}          | ${false}
    `(
      'emits update:web-search-enabled with $expected when the row is activated (current: $webSearchEnabled)',
      ({ webSearchEnabled, expected }) => {
        createComponent({ glFeatures: webSearchOn, propsData: { webSearchEnabled } });

        findWebSearchItem().vm.$emit('action');

        expect(wrapper.emitted('update:web-search-enabled')).toEqual([[expected]]);
      },
    );
  });

  describe('when web search is not allowed for the group', () => {
    const findUnavailableItem = () => wrapper.findComponentByTestId('web-search-unavailable-item');
    const findUnavailableToggle = () =>
      wrapper.findComponentByTestId('web-search-unavailable-toggle');
    const findUnavailableMessage = () => wrapper.findByTestId('web-search-unavailable-message');
    const hintOn = { dapWebSearch: true, dapWebSearchUnavailableHint: true };

    it.each`
      glFeatures                                                    | shown
      ${hintOn}                                                     | ${true}
      ${{ dapWebSearch: true }}                                     | ${false}
      ${{ dapWebSearch: false, dapWebSearchUnavailableHint: true }} | ${false}
    `('shows the disabled item: $shown ($glFeatures)', ({ glFeatures, shown }) => {
      createComponent({ glFeatures, webSearchAllowedForGroup: false });

      expect(findDropdown().exists()).toBe(shown);
      expect(findUnavailableItem().exists()).toBe(shown);
    });

    it('does not show the disabled item or the note when no one can allow web search for the user', () => {
      createComponent({
        glFeatures: hintOn,
        webSearchAllowedForGroup: false,
        webSearchRequestable: false,
        stubs: { GlDisclosureDropdown, GlSprintf },
      });

      expect(findUnavailableItem().exists()).toBe(false);
      expect(findUnavailableMessage().exists()).toBe(false);
    });

    it('does not show the disabled item when the group allows web search', () => {
      createComponent({ glFeatures: hintOn, webSearchAllowedForGroup: true });

      expect(findUnavailableItem().exists()).toBe(false);
      expect(findWebSearchItem().exists()).toBe(true);
    });

    describe('with the hint enabled', () => {
      beforeEach(() => {
        createComponent({ glFeatures: hintOn, webSearchAllowedForGroup: false });
      });

      it('renders the item disabled, with the toggle off and disabled', () => {
        expect(findUnavailableItem().props('disabled')).toBe(true);
        expect(findUnavailableToggle().props()).toMatchObject({
          value: false,
          disabled: true,
          label: 'Web search',
        });
      });

      it('does not render the working web search item', () => {
        expect(findWebSearchItem().exists()).toBe(false);
      });
    });

    it.each`
      dotCom   | message
      ${true}  | ${'Web search is off for this group. An Owner of the top-level group can allow it.'}
      ${false} | ${'Web search is off for this instance. An administrator can allow it.'}
    `('explains who can allow it below the list when dot_com is $dotCom', ({ dotCom, message }) => {
      window.gon = { ...window.gon, dot_com: dotCom };
      createComponent({
        glFeatures: hintOn,
        webSearchAllowedForGroup: false,
        stubs: { GlDisclosureDropdown, GlSprintf },
      });

      expect(findUnavailableMessage().text()).toContain(message);
    });

    it('links "Learn more" to the web search docs with a tracking id', () => {
      createComponent({
        glFeatures: hintOn,
        webSearchAllowedForGroup: false,
        stubs: { GlDisclosureDropdown, GlSprintf },
      });

      const link = findUnavailableMessage().findComponent(GlLink);

      expect(link.text()).toBe('Learn more');
      expect(link.attributes()).toMatchObject({
        href: '/help/user/gitlab_duo_chat/agentic_chat#web-search',
        target: '_blank',
        'data-track-id': 'web-search-unavailable-learn-more',
      });
    });

    it.each`
      glFeatures                | webSearchAllowedForGroup
      ${{ dapWebSearch: true }} | ${false}
      ${hintOn}                 | ${true}
    `(
      'does not render the note when glFeatures is $glFeatures and the group allows web search: $webSearchAllowedForGroup',
      ({ glFeatures, webSearchAllowedForGroup }) => {
        createComponent({
          glFeatures,
          webSearchAllowedForGroup,
          stubs: { GlDisclosureDropdown, GlSprintf },
        });

        expect(findUnavailableMessage().exists()).toBe(false);
      },
    );
  });

  describe('goal row', () => {
    // Replacing the `$refs` entry itself is rejected in Vue 3, where `$refs` is readonly,
    // so the method is stubbed on the dropdown instance the ref already holds.
    const stubCloseAndFocus = () => {
      wrapper.vm.$refs.dropdown.closeAndFocus = jest.fn();

      return wrapper.vm.$refs.dropdown.closeAndFocus;
    };

    // The composer answers whether goal mode can run; this row only renders it.
    it.each([true, false])('renders %p when goal mode is that available', (goalAvailable) => {
      createComponent({ propsData: { goalAvailable } });

      expect(findGoalItem().exists()).toBe(goalAvailable);
    });

    // The blocked state view and the light state manager both rely on this default.
    it('hides the row when availability is not supplied at all', () => {
      createComponent({ glFeatures: webSearchOn });

      expect(findGoalItem().exists()).toBe(false);
    });

    it('names the mode it starts', () => {
      createComponent({ propsData: { goalAvailable: true } });

      expect(findGoalItem().props('item')).toEqual({
        text: 'Goal',
        icon: 'work-item-objective',
      });
    });

    // Names the action the `/goal` command names, so this row and the suggestion menu
    // reach goal mode by one path rather than two. The command stays with the plugin:
    // only the menu, which has a typed token to replace, needs the object itself.
    it('dispatches the goal action without naming a command', () => {
      createComponent({ propsData: { goalAvailable: true } });
      stubCloseAndFocus();

      findGoalItem().vm.$emit('action');

      expect(wrapper.emitted('dispatch-action')).toEqual([['startGoal']]);
    });

    // `auto-close` is off so the web search toggle can be flipped without the menu
    // shutting, which leaves a one-shot action to close it.
    it('closes the dropdown, since it is an action rather than a toggle', () => {
      createComponent({ propsData: { goalAvailable: true } });
      const closeAndFocus = stubCloseAndFocus();

      findGoalItem().vm.$emit('action');

      expect(closeAndFocus).toHaveBeenCalledTimes(1);
    });
  });

  describe('disabled state', () => {
    it('disables the dropdown toggle when the disabled prop is true', () => {
      createComponent({ glFeatures: webSearchOn, propsData: { disabled: true } });

      expect(findDropdown().props('disabled')).toBe(true);
    });
  });
});
