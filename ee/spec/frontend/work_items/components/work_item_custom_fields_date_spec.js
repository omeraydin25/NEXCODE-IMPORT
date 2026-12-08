import Vue, { nextTick } from 'vue';
import VueApollo from 'vue-apollo';
import { GlDatepicker } from '@gitlab/ui';
import { mountExtended, shallowMountExtended } from 'helpers/vue_test_utils_helper';
import { stubComponent } from 'helpers/stub_component';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import createMockApollo from 'helpers/mock_apollo_helper';
import waitForPromises from 'helpers/wait_for_promises';
import WorkItemCustomFieldDate from 'ee/work_items/components/work_item_custom_fields_date.vue';
import { newWorkItemId } from '~/work_items/utils';
import updateWorkItemCustomFieldsMutation from 'ee/work_items/graphql/update_work_item_custom_fields.mutation.graphql';
import WorkItemSidebarWidget from '~/work_items/components/shared/work_item_sidebar_widget.vue';

describe('WorkItemCustomFieldsDate', () => {
  let wrapper;
  let mutationSuccessHandler;
  let focusSpy;

  Vue.use(VueApollo);

  const defaultWorkItemId = 'gid://gitlab/WorkItem/1';

  const buildField = (value) => ({
    customField: {
      id: '1-date',
      fieldType: 'DATE',
      name: 'Date custom field label',
    },
    value,
  });

  const defaultField = buildField('2026-03-15');

  const findEditButton = () => wrapper.findComponentByTestId('edit-button');
  const findApplyButton = () => wrapper.findComponentByTestId('apply-button');
  const findDatepicker = () => wrapper.findComponent(GlDatepicker);
  const findValue = () => wrapper.findByTestId('custom-field-value');
  const findWorkItemSidebarWidget = () => wrapper.findComponent(WorkItemSidebarWidget);

  const createComponent = ({
    canUpdate = true,
    customField = defaultField,
    workItemId = defaultWorkItemId,
    mutationHandler = mutationSuccessHandler,
  } = {}) => {
    wrapper = shallowMountExtended(WorkItemCustomFieldDate, {
      apolloProvider: createMockApollo([[updateWorkItemCustomFieldsMutation, mutationHandler]]),
      propsData: {
        canUpdate,
        customField,
        workItemType: 'Task',
        workItemId,
      },
      stubs: {
        WorkItemSidebarWidget,
        GlDatepicker: stubComponent(GlDatepicker, { methods: { focus: focusSpy } }),
      },
    });
  };

  const startEditing = async () => {
    findEditButton().vm.$emit('click');
    await nextTick();
  };

  const pickDateAndApply = async (date) => {
    await startEditing();
    findDatepicker().vm.$emit('input', date);
    await nextTick();
    findApplyButton().vm.$emit('click');
    await waitForPromises();
  };

  const expectMutationWith = (dateValue) =>
    expect(mutationSuccessHandler).toHaveBeenCalledWith({
      input: {
        id: defaultWorkItemId,
        customFieldsWidget: [{ customFieldId: '1-date', dateValue }],
      },
    });

  beforeEach(() => {
    focusSpy = jest.fn();
    mutationSuccessHandler = jest.fn().mockResolvedValue({
      data: {
        workItemUpdate: {
          workItem: {
            id: defaultWorkItemId,
          },
          errors: [],
        },
      },
    });
  });

  describe('when the custom field type is DATE', () => {
    describe('with a saved date', () => {
      beforeEach(() => {
        createComponent();
      });

      it('renders the field name', () => {
        expect(wrapper.text()).toContain('Date custom field label');
      });

      it('renders the date in a readable format', () => {
        expect(findValue().text()).toBe('Mar 15, 2026');
      });
    });

    describe('without a saved date', () => {
      beforeEach(() => {
        createComponent({ customField: buildField(null) });
      });

      it('renders None', () => {
        expect(findValue().text()).toBe('None');
      });
    });
  });

  describe('when the custom field type is not DATE', () => {
    beforeEach(() => {
      createComponent({
        customField: {
          customField: { id: '1-text', fieldType: 'TEXT', name: 'Text custom field label' },
          value: 'Sample text',
        },
      });
    });

    it('does not render', () => {
      expect(wrapper.findComponent(WorkItemSidebarWidget).exists()).toBe(false);
    });
  });

  describe('when the user cannot update', () => {
    beforeEach(() => {
      createComponent({ canUpdate: false });
    });

    it('does not render the edit button', () => {
      expect(findEditButton().exists()).toBe(false);
    });
  });

  describe('when editing', () => {
    beforeEach(async () => {
      createComponent();
      await startEditing();
    });

    it('focuses the date input on the next frame', () => {
      expect(focusSpy).not.toHaveBeenCalled();

      jest.runOnlyPendingTimers();

      expect(focusSpy).toHaveBeenCalled();
    });

    it('renders a datepicker with the saved date', () => {
      expect(findDatepicker().props()).toMatchObject({
        value: new Date(2026, 2, 15),
        container: 'body',
        showClearButton: true,
        target: null,
        inputId: 'custom-field-date-input-1',
      });
    });

    describe('and a new date is applied', () => {
      beforeEach(async () => {
        findDatepicker().vm.$emit('input', new Date(2026, 3, 1));
        await nextTick();
        findApplyButton().vm.$emit('click');
        await waitForPromises();
      });

      it('sends the date in ISO format', () => {
        expectMutationWith('2026-04-01');
      });
    });

    describe('and the work item updates with the same saved date before the new date is applied', () => {
      beforeEach(async () => {
        findDatepicker().vm.$emit('input', new Date(2026, 3, 1));
        await nextTick();
        await wrapper.setProps({ customField: buildField('2026-03-15') });
        findApplyButton().vm.$emit('click');
        await waitForPromises();
      });

      it('keeps the picked date and sends it', () => {
        expectMutationWith('2026-04-01');
      });
    });

    describe('and the work item updates with a new saved date', () => {
      beforeEach(async () => {
        findDatepicker().vm.$emit('input', new Date(2026, 3, 1));
        await nextTick();
        await wrapper.setProps({ customField: buildField('2026-05-20') });
      });

      it('shows the new saved date in the datepicker', () => {
        expect(findDatepicker().props('value')).toEqual(new Date(2026, 4, 20));
      });
    });

    describe('and the date is cleared', () => {
      beforeEach(async () => {
        findDatepicker().vm.$emit('clear');
        await nextTick();
        findApplyButton().vm.$emit('click');
        await waitForPromises();
      });

      it('sends null', () => {
        expectMutationWith(null);
      });
    });

    describe('and the same date is applied', () => {
      beforeEach(async () => {
        findDatepicker().vm.$emit('input', new Date(2026, 2, 15));
        await nextTick();
        findApplyButton().vm.$emit('click');
        await waitForPromises();
      });

      it('does not send a mutation', () => {
        expect(mutationSuccessHandler).not.toHaveBeenCalled();
      });
    });

    describe('and editing is cancelled with Escape', () => {
      beforeEach(async () => {
        findDatepicker().vm.$emit('input', new Date(2026, 3, 1));
        await nextTick();
        await findDatepicker().trigger('keydown.esc');
        await waitForPromises();
      });

      it('does not send a mutation', () => {
        expect(mutationSuccessHandler).not.toHaveBeenCalled();
      });

      it('keeps the saved date', () => {
        expect(findValue().text()).toBe('Mar 15, 2026');
      });
    });
  });

  describe('when creating a new work item', () => {
    beforeEach(async () => {
      createComponent({ workItemId: newWorkItemId('Task') });
      await pickDateAndApply(new Date(2026, 3, 1));
    });

    it('emits the draft update', () => {
      expect(wrapper.emitted('update-widget-draft')).toEqual([
        [{ customField: { id: '1-date', dateValue: '2026-04-01' } }],
      ]);
    });

    it('does not send a mutation', () => {
      expect(mutationSuccessHandler).not.toHaveBeenCalled();
    });
  });

  describe.each`
    scenario                              | mutationHandler
    ${'the mutation returns an error'}    | ${() => jest.fn().mockResolvedValue({ data: { workItemUpdate: { errors: ['Failed to update'] } } })}
    ${'the mutation request is rejected'} | ${() => jest.fn().mockRejectedValue(new Error())}
  `('when $scenario', ({ mutationHandler }) => {
    beforeEach(async () => {
      jest.spyOn(Sentry, 'captureException');
      createComponent({ mutationHandler: mutationHandler() });
      await pickDateAndApply(new Date(2026, 3, 1));
    });

    it('emits an error message', () => {
      expect(wrapper.emitted('error')).toEqual([
        ['Something went wrong while updating the Task. Please try again.'],
      ]);
    });

    it('reports the error to Sentry', () => {
      expect(Sentry.captureException).toHaveBeenCalled();
    });
  });

  describe('clicks in a real datepicker calendar while editing', () => {
    beforeEach(async () => {
      wrapper = mountExtended(WorkItemCustomFieldDate, {
        apolloProvider: createMockApollo([
          [updateWorkItemCustomFieldsMutation, mutationSuccessHandler],
        ]),
        propsData: {
          canUpdate: true,
          customField: defaultField,
          workItemType: 'Task',
          workItemId: defaultWorkItemId,
        },
      });
      await startEditing();
      findDatepicker().vm.show();
    });

    it.each`
      element             | selector
      ${'month select'}   | ${'.pika-select-month'}
      ${'year select'}    | ${'.pika-select-year'}
      ${'weekday header'} | ${'.pika-table th'}
    `('keeps editing after a click on the $element', async ({ selector }) => {
      const target = document.querySelector(`.pika-single:not(.is-hidden) ${selector}`);

      expect(document.body.contains(target)).toBe(true);
      expect(wrapper.element.contains(target)).toBe(false);

      target.click();
      await nextTick();

      expect(findApplyButton().exists()).toBe(true);
      expect(findWorkItemSidebarWidget().emitted('stop-editing')).toBeUndefined();
    });

    it('stops editing after a click outside the widget and the calendar', async () => {
      document.body.click();
      await nextTick();

      expect(findApplyButton().exists()).toBe(false);
      expect(findWorkItemSidebarWidget().emitted('stop-editing')).toHaveLength(1);
    });
  });
});
