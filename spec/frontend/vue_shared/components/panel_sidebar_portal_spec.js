import { nextTick } from 'vue';
import { mount } from '@vue/test-utils';
import { MountingPortal } from 'portal-vue';
import { stubComponent } from 'helpers/stub_component';
import { setHTMLFixture, resetHTMLFixture } from 'helpers/fixtures';
import PanelSidebarPortal from '~/vue_shared/components/panel_sidebar_portal.vue';

const MountingPortalStub = stubComponent(MountingPortal);

describe('PanelSidebarPortal', () => {
  let wrapper;

  const findMountingPortals = () => wrapper.findAllComponents(MountingPortalStub);
  const $ = (selector) => document.querySelector(selector);

  const createComponent = async (
    slots = { default: 'Sidebar content', actions: 'Sidebar actions' },
  ) => {
    wrapper = mount(PanelSidebarPortal, {
      attachTo: $('#mount-here'),
      stubs: { MountingPortal: MountingPortalStub },
      slots,
    });
    await nextTick();
  };

  afterEach(() => {
    resetHTMLFixture();
  });

  describe('when the panel has no sidebar', () => {
    beforeEach(async () => {
      setHTMLFixture(`
        <div class="js-paneled-view">
          <div id="mount-here"></div>
        </div>
      `);
      await createComponent();
    });

    it('does not render a MountingPortal', () => {
      expect(findMountingPortals()).toHaveLength(0);
    });
  });

  describe('when the panel has a sidebar', () => {
    beforeEach(() => {
      setHTMLFixture(`
        <div class="js-paneled-view">
          <div class="js-panel-sidebar-actions-portal-target" id="existing-id"></div>
          <div class="js-panel-sidebar-body"></div>
          <div id="mount-here"></div>
        </div>
      `);
    });

    it('portals the content to the sidebar body and the actions to the sidebar actions', async () => {
      await createComponent();

      const bodyId = $('.js-panel-sidebar-body').id;

      expect(bodyId).toMatch(/.+/);
      expect(findMountingPortals().wrappers.map((portal) => portal.attributes('mount-to'))).toEqual(
        [`#${bodyId}`, '#existing-id'],
      );
      expect(wrapper.text()).toContain('Sidebar content');
      expect(wrapper.text()).toContain('Sidebar actions');
    });

    it('does not render a MountingPortal for an empty slot', async () => {
      await createComponent({ default: 'Sidebar content' });

      expect(findMountingPortals()).toHaveLength(1);
    });
  });
});
