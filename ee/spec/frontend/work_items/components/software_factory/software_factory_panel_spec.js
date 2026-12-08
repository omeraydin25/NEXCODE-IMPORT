import { GlIcon } from '@gitlab/ui';
import { nextTick } from 'vue';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import { stubComponent } from 'helpers/stub_component';
import DynamicPanel from '~/vue_shared/components/dynamic_panel.vue';
import SoftwareFactoryContent from 'ee/work_items/components/software_factory/software_factory_content.vue';
import SoftwareFactoryPanel from 'ee/work_items/components/software_factory/software_factory_panel.vue';

const WORK_ITEM = { id: 'gid://gitlab/WorkItem/1' };

describe('SoftwareFactoryPanel', () => {
  let wrapper;

  const createComponent = ({ open = true, focusOnOpen = false } = {}) => {
    wrapper = shallowMountExtended(SoftwareFactoryPanel, {
      propsData: {
        open,
        focusOnOpen,
        workItem: WORK_ITEM,
      },
      attachTo: document.body,
      stubs: {
        MountingPortal: { template: '<div><slot></slot></div>' },
        DynamicPanel: stubComponent(DynamicPanel, {
          template: '<div><slot name="header"></slot><slot></slot></div>',
        }),
      },
    });
  };

  const findPanel = () => wrapper.findComponent(DynamicPanel);
  const findContent = () => wrapper.findComponent(SoftwareFactoryContent);
  const findTitle = () => wrapper.findByTestId('software-factory-panel-title');
  const pressEscape = () => document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape' }));

  describe('when open', () => {
    beforeEach(() => {
      createComponent();
    });

    it('renders the panel title with the icon of the header button', () => {
      expect(findTitle().text()).toBe('Software factory');
      expect(findTitle().findComponent(GlIcon).props('name')).toBe('flow-ai');
    });

    it('renders as a narrow panel', () => {
      expect(findPanel().classes()).toContain('contextual-panel-narrow');
    });

    it('renders the content for the work item and its status', () => {
      expect(findContent().props()).toEqual({ workItem: WORK_ITEM });
    });

    describe('when its close button is selected', () => {
      beforeEach(() => {
        findPanel().vm.$emit('close');
      });

      it('emits close', () => {
        expect(wrapper.emitted('close')).toHaveLength(1);
      });
    });

    describe('when the user presses Escape', () => {
      beforeEach(() => {
        pressEscape();
      });

      it('emits close', () => {
        expect(wrapper.emitted('close')).toHaveLength(1);
      });
    });

    describe('when the user presses another key', () => {
      beforeEach(() => {
        document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter' }));
      });

      it('does not emit close', () => {
        expect(wrapper.emitted('close')).toBeUndefined();
      });
    });

    describe.each`
      description                  | html                                                    | focusSelector
      ${'a focused input'}         | ${'<input />'}                                          | ${'input'}
      ${'a focused textarea'}      | ${'<textarea></textarea>'}                              | ${'textarea'}
      ${'a focused editable area'} | ${'<div contenteditable="true" tabindex="0"></div>'}    | ${'div'}
      ${'a focused editor'}        | ${'<div class="js-editor"><button>Bold</button></div>'} | ${'button'}
    `('when Escape belongs to $description', ({ html, focusSelector }) => {
      let container;

      beforeEach(() => {
        container = document.createElement('div');
        container.innerHTML = html;
        document.body.appendChild(container);
        container.querySelector(focusSelector).focus();
        pressEscape();
      });

      afterEach(() => {
        container.remove();
      });

      it('does not emit close', () => {
        expect(wrapper.emitted('close')).toBeUndefined();
      });
    });

    describe.each`
      description        | bodyClass
      ${'an open modal'} | ${'modal-open'}
      ${'an open image'} | ${'image-lightbox-open'}
    `('when Escape belongs to $description', ({ bodyClass }) => {
      beforeEach(() => {
        document.body.classList.add(bodyClass);
        pressEscape();
      });

      afterEach(() => {
        document.body.classList.remove(bodyClass);
      });

      it('does not emit close', () => {
        expect(wrapper.emitted('close')).toBeUndefined();
      });
    });

    describe('when the panel closes', () => {
      beforeEach(async () => {
        jest.spyOn(document, 'removeEventListener');
        await wrapper.setProps({ open: false });
        pressEscape();
      });

      it('stops listening for Escape', () => {
        expect(document.removeEventListener).toHaveBeenCalledWith('keydown', expect.any(Function));
        expect(wrapper.emitted('close')).toBeUndefined();
      });
    });

    describe('when the panel is unmounted', () => {
      beforeEach(() => {
        jest.spyOn(document, 'removeEventListener');
        wrapper.unmount();
      });

      it('stops listening for Escape', () => {
        expect(document.removeEventListener).toHaveBeenCalledWith('keydown', expect.any(Function));
      });
    });
  });

  describe('when closed', () => {
    beforeEach(() => {
      createComponent({ open: false });
    });

    it('renders nothing, and loads nothing', () => {
      expect(findPanel().exists()).toBe(false);
      expect(findContent().exists()).toBe(false);
    });

    it('ignores Escape', () => {
      pressEscape();

      expect(wrapper.emitted('close')).toBeUndefined();
    });

    describe('when the panel opens', () => {
      beforeEach(async () => {
        await wrapper.setProps({ open: true });
        pressEscape();
      });

      it('closes on Escape', () => {
        expect(wrapper.emitted('close')).toHaveLength(1);
      });

      it('leaves focus where it was', () => {
        expect(document.activeElement).toBe(document.body);
      });
    });
  });

  describe('when the panel opens with focus requested', () => {
    beforeEach(async () => {
      createComponent({ open: false, focusOnOpen: true });
      await wrapper.setProps({ open: true });
      await nextTick();
    });

    it('moves focus to the panel title', () => {
      expect(document.activeElement).toBe(findTitle().element);
    });
  });
});
