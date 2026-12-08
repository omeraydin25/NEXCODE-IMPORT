import Vue from 'vue';
import VueApollo from 'vue-apollo';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import { createMockDirective, getBinding } from 'helpers/vue_mock_directive';
import { useLocalStorageSpy } from 'helpers/local_storage_helper';
import createMockApollo from 'helpers/mock_apollo_helper';
import waitForPromises from 'helpers/wait_for_promises';
import setWindowLocation from 'helpers/set_window_location_helper';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import * as urlUtility from '~/lib/utils/url_utility';
import SoftwareFactoryPanel from 'ee/work_items/components/software_factory/software_factory_panel.vue';
import WorkItemSoftwareFactory from 'ee/work_items/components/software_factory/work_item_software_factory.vue';
import workItemSoftwareFactoryQuery from 'ee/work_items/graphql/work_item_software_factory.query.graphql';
import { buildSoftwareFactoryResponse } from 'ee_else_ce_jest/work_items/mock_data';

jest.mock('~/sentry/sentry_browser_wrapper');

Vue.use(VueApollo);

const WORK_ITEM_ID = 'gid://gitlab/WorkItem/1';
const NEXT_WORK_ITEM_ID = 'gid://gitlab/WorkItem/2';
const WORK_ITEM = { id: WORK_ITEM_ID };
const PANEL_CLOSED_STORAGE_KEY = 'work_item_software_factory_panel_closed';

describe('WorkItemSoftwareFactory', () => {
  useLocalStorageSpy();

  let wrapper;
  let queryHandler;
  let workItemsInFactory;

  const createComponent = async ({ activePanel = null, mockTooltip = false } = {}) => {
    wrapper = shallowMountExtended(WorkItemSoftwareFactory, {
      apolloProvider: createMockApollo([[workItemSoftwareFactoryQuery, queryHandler]]),
      propsData: {
        workItem: WORK_ITEM,
        activePanel,
      },
      ...(mockTooltip && { directives: { GlTooltip: createMockDirective('gl-tooltip') } }),
    });
    await waitForPromises();
  };

  const showParam = () => new URLSearchParams(window.location.search).get('show');

  const findButton = () => wrapper.findComponentByTestId('software-factory-header-button');
  const findPanel = () => wrapper.findComponent(SoftwareFactoryPanel);

  beforeEach(() => {
    setWindowLocation('http://test.host/group/project/-/work_items/1');
    workItemsInFactory = [WORK_ITEM_ID, NEXT_WORK_ITEM_ID];
    queryHandler = jest.fn().mockImplementation(({ id }) =>
      Promise.resolve(
        buildSoftwareFactoryResponse({
          id,
          softwareFactory: { canSend: false, inFactory: workItemsInFactory.includes(id) },
        }),
      ),
    );
  });

  it('renders the header button with a tooltip', async () => {
    await createComponent({ mockTooltip: true });

    expect(findButton().attributes('aria-label')).toBe('Software factory');
    expect(getBinding(findButton().element, 'gl-tooltip').value).toBe('Software factory');
  });

  it('passes the work item to the panel', async () => {
    await createComponent({ activePanel: 'software-factory' });

    expect(findPanel().props()).toEqual({
      open: true,
      focusOnOpen: false,
      workItem: WORK_ITEM,
    });
  });

  describe('when the panel is not open', () => {
    beforeEach(async () => {
      await createComponent({ activePanel: 'decision-log' });
    });

    it('keeps the panel closed', () => {
      expect(findPanel().props('open')).toBe(false);
    });
  });

  it('loads whether the work item is in the Software Factory', async () => {
    await createComponent();

    expect(queryHandler).toHaveBeenCalledWith({ id: WORK_ITEM_ID });
  });

  it('renders nothing and opens no panel while that loads', () => {
    createComponent();

    expect(findButton().exists()).toBe(false);
    expect(wrapper.emitted('request-panel')).toBeUndefined();
  });

  describe('when the work item is not in the Software Factory', () => {
    beforeEach(() => {
      workItemsInFactory = [];
    });

    it('renders nothing and opens no panel', async () => {
      await createComponent();

      expect(findButton().exists()).toBe(false);
      expect(findPanel().exists()).toBe(false);
      expect(wrapper.emitted('request-panel')).toBeUndefined();
    });

    describe('when the URL opened the panel', () => {
      beforeEach(async () => {
        setWindowLocation(`?show=software-factory`);
        await createComponent({ activePanel: 'software-factory' });
      });

      it('closes the panel', () => {
        expect(wrapper.emitted('request-panel')).toEqual([[null]]);
      });
    });
  });

  describe('when loading the state fails', () => {
    beforeEach(async () => {
      queryHandler.mockRejectedValue(new Error('GraphQL error'));
      await createComponent();
    });

    it('renders nothing and reports the error', () => {
      expect(findButton().exists()).toBe(false);
      expect(Sentry.captureException).toHaveBeenCalled();
    });
  });

  describe('opening by default', () => {
    it('opens the panel when it renders', async () => {
      await createComponent();

      expect(wrapper.emitted('request-panel')).toEqual([['software-factory']]);
    });

    it('puts the panel in the URL, replacing the history entry', async () => {
      jest.spyOn(urlUtility, 'updateHistory');
      await createComponent();

      expect(showParam()).toBe('software-factory');
      expect(urlUtility.updateHistory).toHaveBeenCalledWith(
        expect.objectContaining({ replace: true }),
      );
    });

    describe('when the URL asks for the panel', () => {
      beforeEach(async () => {
        setWindowLocation(`?show=software-factory`);
        await createComponent();
      });

      it('opens the panel and keeps it in the URL', () => {
        expect(wrapper.emitted('request-panel')).toEqual([['software-factory']]);
        expect(showParam()).toBe('software-factory');
      });
    });

    describe('when the panel is already open', () => {
      beforeEach(async () => {
        await createComponent({ activePanel: 'software-factory' });
      });

      it('does not request the panel again', () => {
        expect(wrapper.emitted('request-panel')).toBeUndefined();
      });
    });

    it('leaves another open panel alone', async () => {
      await createComponent({ activePanel: 'decision-log' });

      expect(wrapper.emitted('request-panel')).toBeUndefined();
    });

    describe.each(['decision-log', 'workplan', 'gid://gitlab/WorkItem/2'])(
      'when the URL asks for %s',
      (panel) => {
        beforeEach(async () => {
          setWindowLocation(`?show=${encodeURIComponent(panel)}`);
          await createComponent();
        });

        it('leaves the panel closed', () => {
          expect(wrapper.emitted('request-panel')).toBeUndefined();
        });
      },
    );

    it('opens the panel for the next work item', async () => {
      await createComponent({ activePanel: 'software-factory' });

      await wrapper.setProps({ activePanel: null, workItem: { id: NEXT_WORK_ITEM_ID } });
      await waitForPromises();

      expect(wrapper.emitted('request-panel')).toEqual([['software-factory']]);
    });

    it('does not open the panel for a next work item that is not in the Software Factory', async () => {
      workItemsInFactory = [WORK_ITEM_ID];
      await createComponent({ activePanel: 'software-factory' });

      await wrapper.setProps({ activePanel: null, workItem: { id: NEXT_WORK_ITEM_ID } });

      expect(wrapper.emitted('request-panel')).toBeUndefined();
      expect(findButton().exists()).toBe(false);

      await waitForPromises();

      expect(wrapper.emitted('request-panel')).toBeUndefined();
    });

    describe('when the user closed the panel before', () => {
      beforeEach(() => {
        localStorage.setItem(PANEL_CLOSED_STORAGE_KEY, true);
      });

      it('leaves the panel closed', async () => {
        await createComponent();

        expect(wrapper.emitted('request-panel')).toBeUndefined();
      });

      describe('when the URL asks for the panel', () => {
        beforeEach(async () => {
          setWindowLocation(`?show=software-factory`);
          await createComponent();
        });

        it('opens the panel', () => {
          expect(wrapper.emitted('request-panel')).toEqual([['software-factory']]);
        });
      });
    });

    it('does not move focus to the panel', async () => {
      await createComponent();

      await wrapper.setProps({ activePanel: 'software-factory' });

      expect(findPanel().props('focusOnOpen')).toBe(false);
    });

    it('does not reopen the panel once it is closed', async () => {
      await createComponent({ activePanel: 'software-factory' });

      await wrapper.setProps({ activePanel: null });

      expect(wrapper.emitted('request-panel')).toBeUndefined();
    });
  });

  describe('Back and Forward', () => {
    const goTo = (search) => {
      setWindowLocation(`http://test.host/group/project/-/work_items/1${search}`);
      window.dispatchEvent(new PopStateEvent('popstate'));
    };

    describe('when the URL asks for the panel and another panel is open', () => {
      beforeEach(async () => {
        await createComponent({ activePanel: 'decision-log' });
        goTo(`?show=software-factory`);
      });

      it('opens the panel', () => {
        expect(wrapper.emitted('request-panel')).toEqual([['software-factory']]);
      });
    });

    describe('when the URL asks for no panel and the panel is open', () => {
      beforeEach(async () => {
        await createComponent({ activePanel: 'software-factory' });
        goTo('');
      });

      it('closes the panel', () => {
        expect(wrapper.emitted('request-panel')).toEqual([[null]]);
      });
    });

    describe('when the URL still asks for the open panel', () => {
      beforeEach(async () => {
        await createComponent({ activePanel: 'software-factory' });
        goTo(`?show=software-factory#childitems`);
      });

      it('leaves the panel alone', () => {
        expect(wrapper.emitted('request-panel')).toBeUndefined();
      });
    });

    describe('when the URL asks for the panel on a work item outside the Software Factory', () => {
      beforeEach(async () => {
        workItemsInFactory = [];
        await createComponent({ activePanel: 'decision-log' });
        goTo(`?show=software-factory`);
      });

      it('does not open the panel', () => {
        expect(wrapper.emitted('request-panel')).toBeUndefined();
      });
    });

    describe('when the component is unmounted', () => {
      beforeEach(async () => {
        await createComponent({ activePanel: 'decision-log' });
        jest.spyOn(window, 'removeEventListener');
        wrapper.unmount();
      });

      it('stops listening for history changes', () => {
        expect(window.removeEventListener).toHaveBeenCalledWith('popstate', expect.any(Function));
      });
    });
  });

  describe('the URL', () => {
    it('keeps the panel in the URL while it is open', async () => {
      await createComponent({ activePanel: 'software-factory' });

      expect(showParam()).toBe('software-factory');
    });

    it('removes the panel from the URL when it closes', async () => {
      await createComponent({ activePanel: 'software-factory' });

      await wrapper.setProps({ activePanel: null });

      expect(showParam()).toBeNull();
    });

    it('replaces the history entry when the panel closes without the user', async () => {
      await createComponent({ activePanel: 'software-factory' });
      jest.spyOn(urlUtility, 'updateHistory');

      await wrapper.setProps({ activePanel: null });

      expect(urlUtility.updateHistory).toHaveBeenCalledWith(
        expect.objectContaining({ replace: true }),
      );
    });

    it('keeps the deep link of the panel that replaced it', async () => {
      await createComponent({ activePanel: 'software-factory' });
      setWindowLocation('?show=decision-log');

      await wrapper.setProps({ activePanel: 'decision-log' });

      expect(showParam()).toBe('decision-log');
    });

    it('leaves the URL alone while another panel is open', async () => {
      setWindowLocation('?show=workplan');
      await createComponent({ activePanel: 'decision-log' });

      expect(showParam()).toBe('workplan');
    });
  });

  describe.each`
    activePanel           | requested             | selected     | pressed
    ${'decision-log'}     | ${'software-factory'} | ${undefined} | ${'false'}
    ${'software-factory'} | ${null}               | ${'true'}    | ${'true'}
  `('when the active panel is $activePanel', ({ activePanel, requested, selected, pressed }) => {
    beforeEach(async () => {
      await createComponent({ activePanel });
    });

    it('shows the button state', () => {
      expect(findButton().attributes('selected')).toBe(selected);
      expect(findButton().attributes('aria-pressed')).toBe(pressed);
    });

    describe('when the button is clicked', () => {
      beforeEach(() => {
        findButton().vm.$emit('click');
      });

      it(`requests ${requested}`, () => {
        expect(wrapper.emitted('request-panel')).toEqual([[requested]]);
      });
    });
  });

  describe('when the panel asks to close', () => {
    beforeEach(async () => {
      await createComponent({ activePanel: 'software-factory' });
      jest.spyOn(findButton().element, 'focus');
      findPanel().vm.$emit('close');
    });

    it('closes the panel', () => {
      expect(wrapper.emitted('request-panel')).toEqual([[null]]);
    });

    it('focuses the header button', () => {
      expect(findButton().element.focus).toHaveBeenCalled();
    });
  });

  describe.each`
    description                                 | close
    ${'clicks the header button'}               | ${() => findButton().vm.$emit('click')}
    ${'closes the panel from inside the panel'} | ${() => findPanel().vm.$emit('close')}
  `('when the user $description', ({ close }) => {
    beforeEach(async () => {
      setWindowLocation('?show=software-factory');
      await createComponent({ activePanel: 'software-factory' });
      jest.spyOn(urlUtility, 'updateHistory');
      close();
    });

    it('remembers that the panel was closed', () => {
      expect(localStorage.setItem).toHaveBeenCalledWith(PANEL_CLOSED_STORAGE_KEY, true);
    });

    it('adds a Back step for closing the panel', () => {
      expect(urlUtility.updateHistory).toHaveBeenCalledWith({
        url: expect.not.stringContaining('show='),
        replace: false,
      });
    });
  });

  describe('when the user opens the panel', () => {
    beforeEach(async () => {
      localStorage.setItem(PANEL_CLOSED_STORAGE_KEY, true);
      await createComponent();
      jest.spyOn(urlUtility, 'updateHistory');
      findButton().vm.$emit('click');
      await wrapper.setProps({ activePanel: 'software-factory' });
    });

    it('forgets that the panel was closed', () => {
      expect(localStorage.setItem).toHaveBeenLastCalledWith(PANEL_CLOSED_STORAGE_KEY, false);
    });

    it('moves focus to the panel', () => {
      expect(findPanel().props('focusOnOpen')).toBe(true);
    });

    it('adds a Back step for the panel', () => {
      expect(urlUtility.updateHistory).toHaveBeenCalledWith({
        url: expect.stringContaining('show=software-factory'),
        replace: false,
      });
    });
  });
});
