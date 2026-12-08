import { nextTick } from 'vue';
import { GlDrawer } from '@gitlab/ui';
import { mountExtended } from 'helpers/vue_test_utils_helper';
import { createMockDirective, getBinding } from 'helpers/vue_mock_directive';
import { DRAWER_Z_INDEX } from '~/lib/utils/constants';
import GovernanceDrawer from 'ee/ai/governance/components/side_panel/governance_drawer.vue';

jest.mock('~/lib/utils/dom_utils', () => ({
  ...jest.requireActual('~/lib/utils/dom_utils'),
  getContentWrapperHeight: jest.fn(() => '48px'),
}));

describe('GovernanceDrawer', () => {
  let wrapper;

  const createComponent = ({ props = {}, attachTo } = {}) => {
    wrapper = mountExtended(GovernanceDrawer, {
      attachTo,
      stubs: { MountingPortal: { template: '<div><slot /></div>' } },
      propsData: { title: 'Audit log', ...props },
      slots: { default: '<p data-testid="view">View</p>' },
      directives: { GlTooltip: createMockDirective('gl-tooltip') },
    });
  };

  const findDrawer = () => wrapper.findComponent(GlDrawer);
  const findTitle = () => wrapper.findByTestId('governance-drawer-title');
  const findSubtitle = () => wrapper.findByTestId('governance-drawer-subtitle');
  const findBack = () => wrapper.findComponentByTestId('governance-drawer-back');
  const findMaximize = () => wrapper.findComponentByTestId('governance-drawer-maximize');
  const findClose = () => wrapper.findComponentByTestId('governance-drawer-close');
  const findBody = () => wrapper.findByTestId('governance-drawer-body');

  describe('by default', () => {
    beforeEach(() => {
      createComponent();
    });

    it('opens a drawer below the top bar with a sticky header', () => {
      expect(findDrawer().props()).toMatchObject({
        open: true,
        headerHeight: '48px',
        headerSticky: true,
        zIndex: DRAWER_Z_INDEX,
      });
    });

    describe('in the panel layout', () => {
      let panels;

      beforeEach(() => {
        panels = document.createElement('div');
        panels.className = 'js-content-panels';
        panels.getBoundingClientRect = () => ({ top: 89 });
        document.body.appendChild(panels);
        createComponent();
      });

      afterEach(() => {
        panels.remove();
      });

      it('starts below the top bar, where the content panels begin', () => {
        expect(findDrawer().props('headerHeight')).toBe('89px');
      });
    });

    it('labels the drawer with its title, shown as a heading', () => {
      expect(findTitle().element.tagName).toBe('H2');
      expect(findTitle().text()).toBe('Audit log');
      expect(findDrawer().attributes('aria-labelledby')).toBe(findTitle().attributes('id'));
    });

    it('shows no subtitle and no Back button', () => {
      expect(findSubtitle().exists()).toBe(false);
      expect(findBack().exists()).toBe(false);
    });

    it('renders the view in a panel container, so @*/panel: utilities apply', () => {
      expect(findBody().classes()).toContain('gl-@container/panel');
      expect(findBody().find('[data-testid="view"]').exists()).toBe(true);
    });

    it('hides the built-in close button, whose event also fires on Escape', () => {
      expect(findDrawer().classes()).toContain('[&_.gl-drawer-close-button]:gl-hidden');
    });

    it('does not close on the built-in close event, since the parent owns Escape', () => {
      findDrawer().vm.$emit('close');

      expect(wrapper.emitted('close')).toBeUndefined();
    });

    it('emits close from its own close button', async () => {
      await findClose().trigger('click');

      expect(findClose().attributes('aria-label')).toBe('Close');
      expect(wrapper.emitted('close')).toHaveLength(1);
    });
  });

  describe('maximize', () => {
    let panels;

    beforeEach(() => {
      createComponent();
    });

    afterEach(() => {
      panels?.remove();
    });

    it('takes half the viewport from md up, and all of it below', () => {
      expect(findDrawer().classes()).toEqual(
        expect.arrayContaining(['!gl-w-full', 'md:!gl-w-1/2']),
      );
      expect(findMaximize().props('icon')).toBe('maximize');
      expect(findMaximize().attributes('aria-label')).toBe('Expand');
      expect(getBinding(findMaximize().element, 'gl-tooltip').value).toBe('Expand');
    });

    it('toggles to the full viewport in place, and back', async () => {
      await findMaximize().trigger('click');

      expect(findDrawer().classes()).toContain('!gl-w-full');
      expect(findDrawer().classes()).not.toContain('md:!gl-w-1/2');
      expect(findMaximize().props('icon')).toBe('minimize');
      expect(findMaximize().attributes('aria-label')).toBe('Back to drawer');
      expect(getBinding(findMaximize().element, 'gl-tooltip').value).toBe('Back to drawer');

      await findMaximize().trigger('click');

      expect(findDrawer().classes()).toContain('md:!gl-w-1/2');
      expect(findMaximize().props('icon')).toBe('maximize');
    });

    it('fills the content area next to the sidebar in the panel layout', async () => {
      panels = document.createElement('div');
      panels.className = 'js-content-panels';
      panels.getBoundingClientRect = () => ({ top: 89, left: 240 });
      document.body.appendChild(panels);

      await findMaximize().trigger('click');

      expect(findDrawer().element.style.width).toBe('calc(100vw - 240px)');
      expect(findDrawer().classes()).not.toContain('!gl-w-full');

      await findMaximize().trigger('click');

      expect(findDrawer().element.style.width).toBe('');
      expect(findDrawer().classes()).toEqual(
        expect.arrayContaining(['!gl-w-full', 'md:!gl-w-1/2']),
      );
    });

    it('does not navigate or close', async () => {
      await findMaximize().trigger('click');

      expect(findMaximize().attributes('href')).toBeUndefined();
      expect(wrapper.emitted()).not.toHaveProperty('close');
      expect(wrapper.emitted()).not.toHaveProperty('back');
    });
  });

  it('shows a subtitle under the title', () => {
    createComponent({ props: { subtitle: 'Filtered to sessions with web-app' } });

    expect(findSubtitle().text()).toBe('Filtered to sessions with web-app');
  });

  it('emits back from its Back button', async () => {
    createComponent({ props: { showBack: true } });

    expect(findBack().text()).toBe('Back');
    expect(findBack().props('icon')).toBe('arrow-left');

    await findBack().trigger('click');

    expect(wrapper.emitted('back')).toHaveLength(1);
  });

  describe('focus', () => {
    beforeEach(() => {
      createComponent({ attachTo: document.body });
    });

    it('moves focus into the drawer', async () => {
      wrapper.vm.focus();
      await nextTick();

      expect(document.activeElement).toBe(findDrawer().element);
    });

    it('keeps the drawer out of the click focus order once focus leaves it', () => {
      const button = document.createElement('button');
      document.body.appendChild(button);

      wrapper.vm.focus();
      button.focus();

      expect(findDrawer().attributes('tabindex')).toBeUndefined();
      button.remove();
    });
  });
});
