import { nextTick } from 'vue';
import { mountExtended } from 'helpers/vue_test_utils_helper';
import PanelSidebarResizer from '~/vue_shared/components/panel_sidebar_resizer.vue';
import AccessiblePanelResizer from '~/vue_shared/components/accessible_panel_resizer.vue';
import PanelResizer from '~/vue_shared/components/panel_resizer.vue';

describe('PanelSidebarResizer', () => {
  let wrapper;

  const createComponent = (props = {}) => {
    wrapper = mountExtended(PanelSidebarResizer, {
      propsData: {
        initialWidth: 220,
        defaultWidth: 220,
        minWidth: 200,
        maxWidth: 600,
        resizeLabel: 'Resize sidebar',
        ...props,
      },
    });
  };

  const findAccessibleResizer = () => wrapper.findComponent(AccessiblePanelResizer);
  const findPanelResizer = () => wrapper.findComponent(PanelResizer);

  it('passes the width and its limits to the accessible panel resizer', () => {
    createComponent({ initialWidth: 300 });

    expect(findAccessibleResizer().props()).toMatchObject({
      value: 300,
      defaultSize: 220,
      side: 'right',
      minSize: 200,
      maxSize: 600,
      ariaLabel: 'Resize sidebar',
    });
  });

  it('requires an initial width', () => {
    expect(PanelSidebarResizer.props.initialWidth.required).toBe(true);
  });

  it('renders a focusable separator', () => {
    createComponent();

    expect(findPanelResizer().attributes()).toMatchObject({
      role: 'separator',
      tabindex: '0',
      'aria-label': 'Resize sidebar',
      'aria-valuenow': '220',
      'data-testid': 'panel-sidebar-resizer',
    });
  });

  it('hides the handle below lg, where the sidebar overlays the content', () => {
    createComponent();

    expect(findPanelResizer().classes()).toEqual(
      expect.arrayContaining(['gl-hidden', '@lg/content-panels:gl-block']),
    );
  });

  it('emits the width while resizing, and the resize start and end', async () => {
    createComponent();

    findPanelResizer().vm.$emit('resize-start');
    findPanelResizer().vm.$emit('update:size', 350);
    findPanelResizer().vm.$emit('resize-end');
    await nextTick();

    expect(wrapper.emitted('resize-start')).toHaveLength(1);
    expect(wrapper.emitted('input')).toEqual([[350]]);
    expect(wrapper.emitted('resize-end')).toHaveLength(1);
    expect(findAccessibleResizer().props('value')).toBe(350);
  });

  it('emits the width the arrow keys step to', async () => {
    createComponent();

    await findPanelResizer().trigger('keydown', { key: 'ArrowRight' });

    expect(wrapper.emitted('input')).toEqual([[244]]);
  });

  it('passes a reset through as null, at the default width', async () => {
    createComponent({ initialWidth: 350 });

    findPanelResizer().vm.$emit('reset-size');
    await nextTick();

    expect(wrapper.emitted('input').at(-1)).toEqual([null]);
    expect(findAccessibleResizer().props('value')).toBe(220);
  });
});
