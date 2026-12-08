import { GlFormCheckbox, GlToggle } from '@gitlab/ui';
import { nextTick } from 'vue';
import { mountExtended } from 'helpers/vue_test_utils_helper';
import StageDrawer from 'ee/ai/duo_agents_platform/pages/software_factory/components/stage_drawer.vue';
import { mockCatalogFlows, validationMessage } from '../mock_data';

const buildStage = {
  name: 'build',
  skipped: false,
  status: 'In dev',
  start: 'automated',
  exit: 'automated',
  flow: 414,
  markMergeRequestsReady: true,
};

const reviewStage = { ...buildStage, name: 'review', exit: 'manual', flow: null };

describe('StageDrawer', () => {
  let wrapper;

  const createComponent = (props = {}) => {
    wrapper = mountExtended(StageDrawer, {
      propsData: {
        open: true,
        stage: buildStage,
        nextStage: { name: 'review', skipped: false, status: 'In review' },
        statusNames: ['In dev', 'Done'],
        flows: mockCatalogFlows,
        ...props,
      },
    });
  };

  const findToggle = () => wrapper.findComponent(GlToggle);
  const findStatusListbox = () => wrapper.findComponentByTestId('status-listbox');
  const findFlowListbox = () => wrapper.findComponentByTestId('flow-listbox');
  const findStartRadios = () => wrapper.findComponentByTestId('start-radio-group');
  const findExitRadios = () => wrapper.findComponentByTestId('exit-radio-group');
  const findMarkReadyGroup = () => wrapper.findByTestId('mark-ready-form-group');
  const findMarkReady = () => findMarkReadyGroup().findComponent(GlFormCheckbox);
  const lastStageUpdate = () => wrapper.emitted('update-stage').at(-1)[0];

  describe('an automated stage', () => {
    beforeEach(() => {
      createComponent();
    });

    it('offers the catalog flows, with the one the file names selected', () => {
      expect(findFlowListbox().props()).toMatchObject({
        selected: 414,
        toggleText: 'Developer flow',
        items: [
          { value: 414, text: 'Developer flow' },
          { value: 415, text: 'Workplan flow' },
          { value: 416, text: 'Custom flow' },
        ],
      });
    });

    it('emits the catalog item ID when a flow is picked', () => {
      findFlowListbox().vm.$emit('select', 415);

      expect(lastStageUpdate()).toEqual({ flow: 415 });
    });

    it('emits the status when one is picked', () => {
      findStatusListbox().vm.$emit('select', 'Done');

      expect(lastStageUpdate()).toEqual({ status: 'Done' });
    });

    it('emits mark merge requests ready', () => {
      findMarkReady().vm.$emit('change', false);

      expect(lastStageUpdate()).toEqual({ mark_merge_requests_ready: false });
    });

    it('says where an automated exit moves the work item', () => {
      expect(wrapper.findByTestId('next-stage').text()).toContain('Review');
    });

    it('writes a status that contains an apostrophe as the project spelled it', () => {
      createComponent({ nextStage: { name: 'review', skipped: false, status: "Won't do" } });

      expect(wrapper.findByTestId('next-stage').text()).toContain("Won't do");
    });

    it('names the next stage alone when it has no status yet', () => {
      createComponent({ nextStage: { name: 'review', skipped: false, status: '' } });

      expect(wrapper.findByTestId('next-stage').text()).toContain('Review');
    });

    it('says an automated exit has nowhere to go when no later stage is active', () => {
      createComponent({ nextStage: null });

      expect(wrapper.findByTestId('next-stage').text()).toContain('No later stage is active');
    });

    it('drops the exit, flow and mark ready when the start becomes manual', () => {
      findStartRadios().vm.$emit('change', 'manual');

      expect(lastStageUpdate()).toEqual({
        start: 'manual',
        exit: 'manual',
        flow: null,
        mark_merge_requests_ready: null,
      });
    });

    it('drops mark ready when the exit becomes manual', () => {
      findExitRadios().vm.$emit('change', 'manual');

      expect(lastStageUpdate()).toEqual({ exit: 'manual', mark_merge_requests_ready: null });
    });

    it('disables the stage', () => {
      findToggle().vm.$emit('change', false);

      expect(wrapper.emitted('toggle-enabled')).toEqual([[{ enabled: false }]]);
    });
  });

  describe('the flow the file names', () => {
    it('resolves a foundational flow reference to its catalog item', () => {
      createComponent({ stage: { ...buildStage, flow: 'developer/v1' } });

      expect(findFlowListbox().props()).toMatchObject({
        selected: 414,
        toggleText: 'Developer flow',
      });
    });

    it('resolves an ID the file quotes to its catalog item', () => {
      createComponent({ stage: { ...buildStage, flow: '414' } });

      expect(findFlowListbox().props('selected')).toBe(414);
    });

    it('calls no flow unknown while the catalog is loading', () => {
      createComponent({ flows: [], flowsLoading: true });

      expect(findFlowListbox().props('items')).toEqual([]);
      expect(findFlowListbox().props('toggleText')).not.toContain('414');
    });

    it('writes a flow that contains an ampersand as the file spelled it', () => {
      createComponent({ stage: { ...buildStage, flow: 'a & b' } });

      expect(findFlowListbox().props('toggleText')).toContain('a & b');
    });

    it('keeps a flow that is not in the catalog selected', () => {
      createComponent({ stage: { ...buildStage, flow: 999 } });

      expect(findFlowListbox().props('selected')).toBe(999);
      expect(findFlowListbox().props('toggleText')).toContain('999');
    });
  });

  describe('a manual stage', () => {
    beforeEach(() => {
      createComponent({ stage: { ...buildStage, start: 'manual', exit: 'manual', flow: null } });
    });

    it('cannot have an automated exit', () => {
      expect(findExitRadios().props('options')[0]).toMatchObject({
        value: 'automated',
        disabled: true,
      });
    });

    it('says why the automated exit is unavailable', () => {
      expect(wrapper.findByTestId('exit-form-group').text()).toContain(
        'only when the start is automated',
      );
    });

    it('has no flow or mark ready field', () => {
      expect(findFlowListbox().exists()).toBe(false);
      expect(findMarkReadyGroup().exists()).toBe(false);
    });

    it('takes the default flow of the stage when the start becomes automated', () => {
      findStartRadios().vm.$emit('change', 'automated');

      expect(lastStageUpdate()).toEqual({ start: 'automated', flow: 414 });
    });
  });

  describe('a stage that is not enabled', () => {
    beforeEach(() => {
      createComponent({ stage: { name: 'build', skipped: true } });
    });

    it('shows nothing but the toggle', () => {
      expect(findToggle().props('value')).toBe(false);
      expect(findStatusListbox().exists()).toBe(false);
      expect(findStartRadios().exists()).toBe(false);
    });

    it('starts and exits automatically, with its default flow, when enabled', () => {
      findToggle().vm.$emit('change', true);

      expect(wrapper.emitted('toggle-enabled')).toEqual([
        [
          {
            enabled: true,
            settings: {
              start: 'automated',
              exit: 'automated',
              mark_merge_requests_ready: true,
              flow: 414,
            },
          },
        ],
      ]);
    });
  });

  describe('a stage that has no default flow', () => {
    beforeEach(() => {
      createComponent({ stage: { name: 'verify', skipped: true } });
    });

    it('leaves the flow out of the settings it is enabled with', () => {
      findToggle().vm.$emit('change', true);

      expect(wrapper.emitted('toggle-enabled')).toEqual([
        [{ enabled: true, settings: { start: 'automated', exit: 'automated' } }],
      ]);
    });
  });

  describe('statuses', () => {
    beforeEach(() => {
      createComponent({
        statusNames: ['Start', 'In dev', 'Done'],
        usedStatuses: { start: 'Triage' },
        canCreateStatus: true,
      });
    });

    it('leaves out the statuses other stages use', () => {
      expect(findStatusListbox().props('items')).toEqual([
        { value: 'In dev', text: 'In dev' },
        { value: 'Done', text: 'Done' },
      ]);
    });

    it('filters by the search term', async () => {
      findStatusListbox().vm.$emit('search', 'do');
      await nextTick();

      expect(findStatusListbox().props('items')).toEqual([{ value: 'Done', text: 'Done' }]);
    });

    it('forgets the search term when the drawer moves to another stage', async () => {
      findStatusListbox().vm.$emit('search', 'do');
      await wrapper.setProps({ stage: { ...buildStage, name: 'plan' } });

      expect(findStatusListbox().props('items')).toHaveLength(2);
    });

    it('emits create-status with the search term', async () => {
      findStatusListbox().vm.$emit('search', ' Verification ');
      await nextTick();
      wrapper.findComponentByTestId('create-status-button').vm.$emit('click');

      expect(wrapper.emitted('create-status')).toEqual([['Verification']]);
    });
  });

  describe('the review stage', () => {
    beforeEach(() => {
      createComponent({ stage: reviewStage });
    });

    it('cannot have an automated exit', () => {
      expect(findExitRadios().props('options')[0].disabled).toBe(true);
    });

    it('says why, which is not the reason a manual start gives', () => {
      expect(wrapper.findByTestId('exit-form-group').text()).toContain('a person merges');
    });
  });

  describe('validation messages', () => {
    it('shows an error on the field it is about, and marks the field invalid', () => {
      createComponent({
        errors: [validationMessage('stages.build.flow', 'The flow is not a flow.')],
      });

      expect(wrapper.findByTestId('flow-form-group').text()).toContain('The flow is not a flow.');
      expect(wrapper.findByTestId('flow-form-group').classes()).toContain('is-invalid');
    });

    // GlFormGroup's state does not reach a listbox toggle, so the toggle is marked separately.
    it('marks the flow listbox itself as invalid, not just the group around it', () => {
      createComponent({
        errors: [validationMessage('stages.build.flow', 'The flow is not a flow.')],
      });

      expect(findFlowListbox().props('toggleClass')).toBe('!gl-shadow-inner-1-red-400');
    });

    it('leaves the flow listbox unmarked when there is no error', () => {
      createComponent();

      expect(findFlowListbox().props('toggleClass')).toBeNull();
    });

    it('shows a warning on the field it is about, without marking the field invalid', () => {
      createComponent({
        warnings: [
          validationMessage('stages.build.flow', 'The flow is not enabled.', 'flow_not_enabled'),
        ],
      });

      expect(wrapper.findByTestId('flow-warning').text()).toBe('The flow is not enabled.');
      expect(wrapper.findByTestId('flow-form-group').classes()).not.toContain('is-invalid');
    });

    // The status takes its path from `statusMessagePath`, not `stageMessagePath` like the rest.
    it('shows a warning about the status beside the status', () => {
      createComponent({
        warnings: [validationMessage('status.build', 'The status is odd.', 'unknown_key')],
      });

      expect(wrapper.findByTestId('status-warning').text()).toBe('The status is odd.');
      expect(wrapper.findByTestId('status-form-group').classes()).not.toContain('is-invalid');
    });

    it('shows a warning about the exit beside the exit', () => {
      createComponent({
        warnings: [validationMessage('stages.build.exit', 'Chaining is off.', 'chaining_off')],
      });

      expect(wrapper.findByTestId('exit-warning').text()).toBe('Chaining is off.');
    });

    it('collects messages that belong to no field at the top', () => {
      createComponent({
        errors: [validationMessage('stages.build', 'The stage is wrong.')],
        warnings: [validationMessage('stages.build.nope', 'nope is ignored.', 'unknown_key')],
      });

      expect(wrapper.findByTestId('stage-drawer-errors').text()).toContain('The stage is wrong.');
      expect(wrapper.findByTestId('stage-drawer-warnings').text()).toContain('nope is ignored.');
    });

    it('collects messages about a field it is not showing at the top', () => {
      createComponent({
        stage: { ...buildStage, start: 'manual', exit: 'manual', flow: 414 },
        errors: [validationMessage('stages.build.flow', 'A flow needs an automated start.')],
      });

      expect(wrapper.findByTestId('stage-drawer-errors').text()).toContain(
        'A flow needs an automated start.',
      );
    });
  });
});
