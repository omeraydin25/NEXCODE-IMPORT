import { GlCollapsibleListbox, GlIcon } from '@gitlab/ui';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import { stubComponent } from 'helpers/stub_component';
import WizardControls from 'ee/policy_store/components/editor/wizard_controls.vue';

describe('WizardControls', () => {
  let wrapper;

  const buildSteps = (statuses, reachable) =>
    statuses.map((status, index) => ({
      id: `step-${index}`,
      number: index + 1,
      label: `Step ${index + 1}`,
      status,
      isLast: index === statuses.length - 1,
      reachable: reachable[index],
    }));

  const createComponent = ({
    statuses = ['current', 'upcoming', 'upcoming'],
    reachable = [true, true, true],
    mode = 'enforce',
    modeSelectable,
  } = {}) => {
    wrapper = shallowMountExtended(WizardControls, {
      propsData: { steps: buildSteps(statuses, reachable), mode, modeSelectable },
      // The pill lives in the listbox's toggle slot; the default stub would swallow it.
      // Only the toggle slot renders: the list-item slot needs an `item` scope the
      // stub cannot supply.
      stubs: {
        GlCollapsibleListbox: stubComponent(GlCollapsibleListbox, {
          template: '<div><slot name="toggle"></slot></div>',
        }),
      },
    });
  };

  const findSteps = () => wrapper.findByTestId('wizard-steps');
  const findStepButtons = () => wrapper.findAllByTestId('wizard-step-button');
  const findModeSelector = () => wrapper.findComponent(GlCollapsibleListbox);
  const findModeToggle = () => wrapper.findComponentByTestId('mode-toggle');
  const findModeReservation = () => wrapper.findByTestId('mode-reservation');

  it('renders every step label', () => {
    createComponent();

    ['Step 1', 'Step 2', 'Step 3'].forEach((label) => {
      expect(findSteps().text()).toContain(label);
    });
  });

  it('renders a connector between steps but not after the last', () => {
    createComponent();

    expect(findSteps().findAll('[aria-hidden="true"]')).toHaveLength(2);
  });

  it('marks only the current step with aria-current', () => {
    createComponent({ statuses: ['complete', 'current', 'upcoming'] });

    const current = findSteps().findAll('[aria-current="step"]');
    expect(current).toHaveLength(1);
    expect(current.at(0).text()).toContain('Step 2');
  });

  it('replaces the number with a check once a step is complete', () => {
    createComponent({ statuses: ['complete', 'current', 'upcoming'] });

    expect(findSteps().findComponent(GlIcon).props('name')).toBe('check');
  });

  it('shows the selected enforcement mode on the pill', () => {
    createComponent({ mode: 'warn' });

    expect(findModeSelector().props('selected')).toBe('warn');
    expect(findModeToggle().text()).toContain('Warn');
    expect(findModeToggle().findComponent(GlIcon).props('name')).toBe('status-alert');
  });

  it('labels the dropdown with an enforcement mode header', () => {
    createComponent();

    expect(findModeSelector().props('headerText')).toBe('Enforcement mode');
  });

  it.each([
    ['enforce', '!gl-bg-feedback-danger'],
    ['warn', '!gl-bg-feedback-warning'],
    ['audit', '!gl-bg-feedback-neutral'],
  ])('tints the %s pill without resizing its reserved container', (mode, tint) => {
    createComponent({ mode });

    expect(findModeToggle().classes()).toContain(tint);
    // The wrapper reserves a fixed width so a longer or shorter mode label
    // cannot shift the sibling step indicator.
    expect(findModeReservation().classes()).toContain('gl-w-31');
  });

  it('offers the modes in their fixed order', () => {
    createComponent();

    expect(
      findModeSelector()
        .props('items')
        .map(({ value }) => value),
    ).toEqual(['enforce', 'warn', 'audit']);
  });

  // The descriptions are approved UI copy, so a rewording must be deliberate.
  it.each([
    ['enforce', "A change that doesn't meet the policy is stopped or put back."],
    ['warn', "People and agents see what the policy requires, and aren't stopped."],
    [
      'audit',
      "Nothing is shown to the people or agents it affects. Results are recorded in the policy's activity.",
    ],
  ])('describes the %s mode with its approved copy', (mode, description) => {
    createComponent();

    const modeByValue = (value) =>
      findModeSelector()
        .props('items')
        .find((item) => item.value === value);

    expect(modeByValue(mode).description).toBe(description);
  });

  describe('mode selection', () => {
    it('offers the mode picker by default', () => {
      createComponent();

      expect(findModeSelector().exists()).toBe(true);
    });

    it('hides the mode picker when the mode cannot be chosen', () => {
      createComponent({ modeSelectable: false });

      expect(findModeSelector().exists()).toBe(false);
    });
  });

  describe('step selection', () => {
    it('renders every step as a button', () => {
      createComponent();

      expect(findStepButtons()).toHaveLength(3);
    });

    it('emits the index of the step that was clicked', async () => {
      createComponent();

      await findStepButtons().at(2).trigger('click');

      expect(wrapper.emitted('select-step')).toEqual([[2]]);
    });

    it('disables a step that cannot be reached yet', () => {
      createComponent({ reachable: [true, true, false] });

      expect(findStepButtons().at(1).attributes('disabled')).toBeUndefined();
      expect(findStepButtons().at(2).attributes('disabled')).toBeDefined();
    });

    it('mutes a step that cannot be reached yet so the gating is visible', () => {
      createComponent({ reachable: [true, true, false] });

      expect(findStepButtons().at(1).classes()).toContain('gl-cursor-pointer');
      expect(findStepButtons().at(2).classes()).toContain('gl-opacity-5');
    });
  });

  it('re-emits a mode selection', () => {
    createComponent();

    findModeSelector().vm.$emit('select', 'audit');

    expect(wrapper.emitted('select-mode')).toEqual([['audit']]);
  });
});
