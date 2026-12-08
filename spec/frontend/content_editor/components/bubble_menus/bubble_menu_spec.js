import { BubbleMenuPlugin } from '@tiptap/extension-bubble-menu';
import { nextTick } from 'vue';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import { useMockResizeObserver } from 'helpers/mock_dom_observer';
import BubbleMenu from '~/content_editor/components/bubble_menus/bubble_menu.vue';
import { createTestEditor } from '../../test_utils';

jest.mock('@tiptap/extension-bubble-menu');

describe('content_editor/components/bubble_menus/bubble_menu', () => {
  const { trigger: triggerResize } = useMockResizeObserver();

  let wrapper;
  let tiptapEditor;
  const pluginKey = 'key';
  const shouldShow = jest.fn();
  const tippyOptions = { placement: 'bottom' };
  const pluginInitializationResult = {};

  const buildEditor = () => {
    tiptapEditor = createTestEditor();
  };

  const createWrapper = (propsData = {}) => {
    wrapper = shallowMountExtended(BubbleMenu, {
      provide: {
        tiptapEditor,
      },
      propsData: {
        pluginKey,
        shouldShow,
        tippyOptions,
        ariaLabel: 'Review or edit media',
        ...propsData,
      },
      slots: {
        default: '<div>menu content</div>',
      },
    });
  };

  const setupMocks = () => {
    BubbleMenuPlugin.mockReturnValueOnce(pluginInitializationResult);
    jest.spyOn(tiptapEditor, 'registerPlugin').mockImplementationOnce(() => true);
  };

  const invokeTippyEvent = (eventName, eventArgs) => {
    const pluginConfig = BubbleMenuPlugin.mock.calls[0][0];

    pluginConfig.tippyOptions[eventName](eventArgs);
  };

  beforeEach(() => {
    buildEditor();
    setupMocks();
  });

  it('initializes BubbleMenuPlugin', async () => {
    createWrapper({});

    await nextTick();

    expect(BubbleMenuPlugin).toHaveBeenCalledWith({
      pluginKey,
      editor: tiptapEditor,
      shouldShow,
      element: wrapper.vm.$el,
      tippyOptions: expect.objectContaining({
        onHidden: expect.any(Function),
        onShow: expect.any(Function),
        popperOptions: {
          strategy: 'absolute',
        },
        maxWidth: '400px',
        aria: { expanded: false },
        ...tippyOptions,
      }),
    });

    expect(tiptapEditor.registerPlugin).toHaveBeenCalledWith(pluginInitializationResult);
  });

  describe('when tippyOptions sets aria.expanded', () => {
    const getAriaOptions = () => BubbleMenuPlugin.mock.calls[0][0].tippyOptions.aria;

    beforeEach(async () => {
      createWrapper({ tippyOptions: { aria: { content: 'describedby', expanded: true } } });

      await nextTick();
    });

    it('forces aria.expanded to false', () => {
      expect(getAriaOptions().expanded).toBe(false);
    });

    it('keeps the other aria options', () => {
      expect(getAriaOptions().content).toBe('describedby');
    });
  });

  it('does not render default slot by default', async () => {
    createWrapper({});

    await nextTick();

    expect(wrapper.text()).not.toContain('menu content');
  });

  describe('when onShow event handler is invoked', () => {
    const onShowArgs = {};

    beforeEach(async () => {
      createWrapper({});

      await nextTick();

      invokeTippyEvent('onShow', onShowArgs);
    });

    it('displays the menu content', () => {
      expect(wrapper.text()).toContain('menu content');
    });

    it('has an accessible label', () => {
      expect(wrapper.attributes('aria-label')).toEqual('Review or edit media');
    });

    it('emits show event', () => {
      expect(wrapper.emitted('show')).toEqual([[onShowArgs]]);
    });
  });

  describe('when the editor resizes', () => {
    const tippyInstance = { popperInstance: { update: jest.fn() } };

    beforeEach(async () => {
      createWrapper({});

      await nextTick();

      invokeTippyEvent('onShow', tippyInstance);
    });

    it('updates the menu position while the menu is shown', () => {
      triggerResize(tiptapEditor.view.dom);

      expect(tippyInstance.popperInstance.update).toHaveBeenCalledTimes(1);
    });

    it('does not update the menu position after the menu is hidden', () => {
      invokeTippyEvent('onHidden', tippyInstance);
      triggerResize(tiptapEditor.view.dom);

      expect(tippyInstance.popperInstance.update).not.toHaveBeenCalled();
    });
  });

  describe('when onHidden event handler is invoked', () => {
    const onHiddenArgs = {};

    beforeEach(async () => {
      createWrapper({});

      await nextTick();

      invokeTippyEvent('onShow', onHiddenArgs);
      invokeTippyEvent('onHidden', onHiddenArgs);
    });

    it('displays the menu content', () => {
      expect(wrapper.text()).not.toContain('menu content');
    });

    it('emits show event', () => {
      expect(wrapper.emitted('hidden')).toEqual([[onHiddenArgs]]);
    });
  });
});
