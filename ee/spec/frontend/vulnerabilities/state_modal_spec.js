import { nextTick } from 'vue';
import { GlModal, GlForm, GlFormGroup, GlCollapsibleListbox } from '@gitlab/ui';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import { VULNERABILITY_STATE_OBJECTS, DISMISSAL_REASONS } from 'ee/vulnerabilities/constants';
import StateModal from 'ee/vulnerabilities/components/state_modal.vue';
import { dismissalDescriptions } from 'ee_jest/vulnerabilities/mock_data';

const { dismissed, ...VULNERABILITY_STATE_OBJECTS_WITHOUT_DISMISSED } = VULNERABILITY_STATE_OBJECTS;
const statesWithoutDismissed = Object.values(VULNERABILITY_STATE_OBJECTS_WITHOUT_DISMISSED).map(
  (stateObject) => stateObject.state,
);
const dismissalReasons = Object.keys(DISMISSAL_REASONS);
const allActions = Object.values(VULNERABILITY_STATE_OBJECTS).map(({ action }) => action);

describe('StateModal', () => {
  let wrapper;

  const createWrapper = ({
    modalId = 'modal-id',
    state = 'detected',
    dismissalReason,
    comment,
    allowedActions = allActions,
    stubs,
  } = {}) => {
    wrapper = shallowMountExtended(StateModal, {
      propsData: { modalId, state, dismissalReason, comment, allowedActions },
      provide: { dismissalDescriptions },
      stubs: { GlFormGroup, ...stubs },
    });
  };

  const findModal = () => wrapper.findComponent(GlModal);
  const findStatusFormGroup = () =>
    wrapper.findComponentByTestId('vulnerability-status-form-group');
  const findStatusListbox = () => wrapper.findComponentByTestId('vulnerability-status-listbox');
  const findCommentFormGroup = () =>
    wrapper.findComponentByTestId('vulnerability-comment-form-group');
  const findCommentInput = () => wrapper.findComponentByTestId('vulnerability-comment-input');

  const submitForm = () => {
    wrapper.findComponent(GlForm).vm.$emit('submit', {
      preventDefault: jest.fn(),
    });
  };

  beforeEach(createWrapper);

  it('passes correct props to modal', () => {
    expect(findModal().props()).toMatchObject({
      size: 'sm',
      modalId: 'modal-id',
      title: 'Change status',
      actionPrimary: { text: 'Change status' },
      actionCancel: { text: 'Cancel' },
    });
  });

  /**
   * When the modal is shown, we reset the state, such that we start from
   * a clean slate after closing the modal. We do not do this on hidden because
   * the prop values might still change after an API call.
   */
  it('resets after show event', async () => {
    findStatusListbox().vm.$emit('select', 'mitigating_control');
    await nextTick();
    findCommentInput().vm.$emit('input', 'test comment');

    findModal().vm.$emit('show');
    await nextTick();

    expect(findStatusListbox().props('selected')).toBe('detected');
    expect(findCommentInput().attributes('value')).toBe(undefined);
  });

  describe('status', () => {
    it('shows form group', () => {
      expect(findStatusFormGroup().props()).toMatchObject({
        label: 'Status',
        invalidFeedback: 'New status must be different than current status.',
      });
    });

    it.each(statesWithoutDismissed)(
      'passes state as selected prop for "%s" and has correct toggle text',
      (state) => {
        createWrapper({ state });

        expect(findStatusListbox().props('selected')).toBe(state);
        expect(findStatusListbox().props('toggleText')).toBe(
          VULNERABILITY_STATE_OBJECTS[state].buttonText,
        );
      },
    );

    it.each(dismissalReasons)(
      'passes dismissal reason as selected prop for "%s" and correct toggle text',
      (dismissalReason) => {
        createWrapper({ state: 'dismissed', dismissalReason });

        expect(findStatusListbox().props('selected')).toBe(dismissalReason);
        expect(findStatusListbox().props('toggleText')).toBe(
          `Dismissed: ${DISMISSAL_REASONS[dismissalReason]}`,
        );
      },
    );

    it('passes null if dismissed without dismissal reason', () => {
      createWrapper({ state: 'dismissed' });

      expect(findStatusListbox().props('selected')).toBe(null);
      expect(findStatusListbox().props('toggleText')).toBe('Dismissed');
    });

    it('shows correct items', () => {
      createWrapper({ stubs: { GlCollapsibleListbox } });

      const statesText = Object.values(VULNERABILITY_STATE_OBJECTS_WITHOUT_DISMISSED)
        .map((item) => `${item.dropdownText} ${item.dropdownDescription}`)
        .join('');
      const dismissalsText = Object.entries(DISMISSAL_REASONS)
        .map(([key, value]) => `${value} ${dismissalDescriptions[key]}`)
        .join('');
      expect(findStatusListbox().text()).toMatchInterpolatedText(`${statesText} ${dismissalsText}`);
    });

    describe('with allowedActions', () => {
      const findGroupOptions = () =>
        findStatusListbox()
          .props('items')
          .map(({ options }) => options.map(({ value }) => value));

      it('shows only the dismissal reasons when the user can only dismiss', () => {
        createWrapper({ allowedActions: ['dismiss'] });

        expect(findGroupOptions()).toEqual([dismissalReasons]);
      });

      it('shows only the allowed states when the user cannot dismiss', () => {
        createWrapper({ allowedActions: ['confirm', 'resolve'] });

        expect(findGroupOptions()).toEqual([['confirmed', 'resolved']]);
      });

      it('shows all states and dismissal reasons when every action is allowed', () => {
        createWrapper();

        expect(findGroupOptions()).toEqual([statesWithoutDismissed, dismissalReasons]);
      });
    });

    it('updates status when selecting item', async () => {
      findStatusListbox().vm.$emit('select', 'resolved');
      await nextTick();
      expect(findStatusListbox().props('selected')).toBe('resolved');
    });

    it('does not clear comment when status is updated', async () => {
      findCommentInput().vm.$emit('input', 'test comment');
      findStatusListbox().vm.$emit('select', 'resolved');
      await nextTick();
      expect(findCommentInput().attributes('value')).toBe('test comment');
    });
  });

  describe('comment', () => {
    it('shows form group', () => {
      expect(findCommentFormGroup().props()).toMatchObject({
        label: 'Comment',
      });
    });

    it('shows required comment label when dismissing', () => {
      createWrapper({ state: 'dismissed' });

      expect(findCommentFormGroup().props()).toMatchObject({
        label: 'Comment (required)',
        invalidFeedback: 'A comment is required when dismissing.',
      });
    });

    it('shows existing comment', () => {
      createWrapper({ comment: 'test comment' });
      expect(findCommentInput().attributes('value')).toBe('test comment');
    });
  });

  describe('validation', () => {
    describe('when the user cannot set the current status', () => {
      beforeEach(() => {
        createWrapper({
          state: 'dismissed',
          dismissalReason: 'used_in_tests',
          allowedActions: ['revert', 'confirm', 'resolve'],
        });
      });

      it('is not valid and explains why', async () => {
        findCommentInput().vm.$emit('input', 'test comment');
        submitForm();
        await nextTick();

        expect(findStatusFormGroup().props('invalidFeedback')).toBe(
          "You don't have permission to set this status.",
        );
        expect(wrapper.emitted('change')).toBeUndefined();
      });

      it('is valid after selecting a status the user can set', async () => {
        findStatusListbox().vm.$emit('select', 'confirmed');
        submitForm();
        await nextTick();

        expect(wrapper.emitted('change')).toMatchObject([[{ action: 'confirm' }]]);
      });
    });

    it('is not valid when status is not changed', async () => {
      submitForm();
      await nextTick();
      expect(findStatusFormGroup().props('state')).toBe(false);
      expect(findStatusFormGroup().props('invalidFeedback')).toBe(
        'New status must be different than current status.',
      );
      expect(wrapper.emitted('change')).toBeUndefined();
    });

    it('is valid when status is changed', async () => {
      findStatusListbox().vm.$emit('select', 'resolved');
      submitForm();
      await nextTick();
      expect(findStatusFormGroup().props('state')).toBe(true);
      expect(wrapper.emitted('change')).toMatchObject([
        [{ action: 'resolve', comment: null, dismissalReason: undefined }],
      ]);
    });

    it('is not valid when not providing comment for dismissed status', async () => {
      findStatusListbox().vm.$emit('select', 'acceptable_risk');
      submitForm();
      await nextTick();
      expect(findCommentFormGroup().props('state')).toBe(false);
      expect(wrapper.emitted('change')).toBeUndefined();
    });

    it('is valid when providing comment for dismissed status', async () => {
      findStatusListbox().vm.$emit('select', 'acceptable_risk');
      findCommentInput().vm.$emit('input', 'test comment');
      submitForm();
      await nextTick();
      expect(findCommentFormGroup().props('state')).toBe(true);
      expect(wrapper.emitted('change')).toMatchObject([
        [{ action: 'dismiss', comment: 'test comment', dismissalReason: 'ACCEPTABLE_RISK' }],
      ]);
    });
  });
});
