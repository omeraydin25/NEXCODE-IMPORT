import { GlCard, GlCollapsibleListbox, GlFormGroup } from '@gitlab/ui';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import { stubComponent } from 'helpers/stub_component';
import { MERGE_REQUEST_ACTIONS } from 'ee/ai/duo_agents_platform/constants';
import EventActionsConfiguration from 'ee/ai/duo_agents_platform/pages/flow_triggers/components/event_configurations/event_actions_configuration.vue';

describe('EventActionsConfiguration', () => {
  let wrapper;

  const mockScope = 'merge_request';
  const mockField = 'action';
  const mockFeatureFlaggedAction = {
    text: 'Approved',
    value: 'approved',
    featureFlag: 'someFeatureFlag',
  };
  const mockPlainAction = { text: 'Merged', value: 'merged' };
  const mockActions = [mockFeatureFlaggedAction, mockPlainAction];

  const createFilterMock = (values) => ({
    [mockScope]: { rules: [{ field: mockField, operator: 'in', value: values }] },
  });

  const createWrapper = ({ props = {}, glFeatures = {} } = {}) => {
    wrapper = shallowMountExtended(EventActionsConfiguration, {
      propsData: {
        scope: mockScope,
        field: mockField,
        actions: mockActions,
        listboxHeaderText: 'Listbox header',
        ...props,
      },
      provide: {
        glFeatures: {
          someFeatureFlag: true,
          ...glFeatures,
        },
      },
      stubs: {
        GlCard: stubComponent(GlCard, {
          template: '<div><slot name="header"></slot><slot></slot></div>',
        }),
      },
    });
  };

  const findListbox = () => wrapper.findComponent(GlCollapsibleListbox);
  const findFormGroup = () => wrapper.findComponent(GlFormGroup);

  describe('action options', () => {
    describe('when feature flag is on', () => {
      beforeEach(() => {
        createWrapper();
      });

      it('renders flagged actions and all unflagged actions', () => {
        expect(findListbox().props('items')).toEqual([
          { text: 'Approved', value: 'approved' },
          { text: 'Merged', value: 'merged' },
        ]);
      });
    });

    describe('when feature flag is off', () => {
      beforeEach(() => {
        createWrapper({ glFeatures: { someFeatureFlag: false } });
      });

      it('omits the flagged action', () => {
        expect(findListbox().props('items')).toEqual([{ text: 'Merged', value: 'merged' }]);
      });
    });

    describe('with the merge request actions', () => {
      const findItemValues = () =>
        findListbox()
          .props('items')
          .map(({ value }) => value);

      describe('when dapSoftwareFactory is on', () => {
        beforeEach(() => {
          createWrapper({
            props: { actions: MERGE_REQUEST_ACTIONS },
            glFeatures: { dapSoftwareFactory: true },
          });
        });

        it('offers changes requested', () => {
          expect(findListbox().props('items')).toContainEqual({
            text: 'Changes requested',
            value: 'requested_changes',
          });
        });
      });

      describe('when dapSoftwareFactory is off', () => {
        beforeEach(() => {
          createWrapper({ props: { actions: MERGE_REQUEST_ACTIONS } });
        });

        it('does not offer changes requested', () => {
          expect(findItemValues()).not.toContain('requested_changes');
        });

        it('offers merged', () => {
          expect(findItemValues()).toContain('merged');
        });
      });

      describe('when the flow is Duo Developer', () => {
        beforeEach(() => {
          createWrapper({
            props: { actions: MERGE_REQUEST_ACTIONS, foundationalFlowReference: 'developer/v1' },
            glFeatures: { dapSoftwareFactory: true },
          });
        });

        it('offers pipeline failed', () => {
          expect(findListbox().props('items')).toContainEqual({
            text: 'Pipeline failed',
            value: 'pipeline_failed',
          });
        });
      });

      describe('when the flow is Duo Developer and dapSoftwareFactory is off', () => {
        beforeEach(() => {
          createWrapper({
            props: { actions: MERGE_REQUEST_ACTIONS, foundationalFlowReference: 'developer/v1' },
          });
        });

        it('does not offer pipeline failed', () => {
          expect(findItemValues()).not.toContain('pipeline_failed');
        });
      });

      describe.each`
        description                         | foundationalFlowReference
        ${'another foundational flow'}      | ${'fix_pipeline/v1'}
        ${'no foundational flow reference'} | ${null}
      `('when the flow has $description', ({ foundationalFlowReference }) => {
        beforeEach(() => {
          createWrapper({
            props: { actions: MERGE_REQUEST_ACTIONS, foundationalFlowReference },
            glFeatures: { dapSoftwareFactory: true },
          });
        });

        it('does not offer pipeline failed', () => {
          expect(findItemValues()).not.toContain('pipeline_failed');
        });

        it('offers the actions of every flow', () => {
          expect(findItemValues()).toContain('requested_changes');
        });
      });

      describe('when pipeline failed is selected and the flow is not Duo Developer', () => {
        beforeEach(() => {
          createWrapper({
            props: {
              actions: MERGE_REQUEST_ACTIONS,
              foundationalFlowReference: null,
              value: createFilterMock(['pipeline_failed']),
            },
            glFeatures: { dapSoftwareFactory: true },
          });
        });

        it('keeps pipeline failed listed and selected, so the user can clear it', () => {
          expect(findItemValues()).toContain('pipeline_failed');
          expect(findListbox().props('selected')).toEqual(['pipeline_failed']);
        });

        it('stops listing pipeline failed once the user clears it', async () => {
          await findListbox().vm.$emit('select', []);
          await wrapper.setProps({ value: wrapper.emitted('input').at(-1)[0] });

          expect(findItemValues()).not.toContain('pipeline_failed');
        });
      });

      describe('when aiFlowTriggerMergeRequestPushed is on', () => {
        beforeEach(() => {
          createWrapper({
            props: { actions: MERGE_REQUEST_ACTIONS },
            glFeatures: { aiFlowTriggerMergeRequestPushed: true },
          });
        });

        it('offers pushed', () => {
          expect(findListbox().props('items')).toContainEqual({ text: 'Pushed', value: 'pushed' });
        });
      });

      describe('when aiFlowTriggerMergeRequestPushed is off', () => {
        beforeEach(() => {
          createWrapper({ props: { actions: MERGE_REQUEST_ACTIONS } });
        });

        it('does not offer pushed', () => {
          expect(findItemValues()).not.toContain('pushed');
        });
      });
    });
  });

  describe('toggle text', () => {
    it('falls back to the listbox header when nothing is selected', () => {
      createWrapper();

      expect(findListbox().props('toggleText')).toBe('Listbox header');
    });

    describe('when actions are selected', () => {
      beforeEach(() => {
        const approvedAndMergedFilter = createFilterMock(['approved', 'merged']);
        createWrapper({ props: { value: approvedAndMergedFilter } });
      });

      it('joins the selected action labels', () => {
        expect(findListbox().props('toggleText')).toBe('Approved, Merged');
      });
    });
  });

  describe('display props', () => {
    it('forwards the listbox header text', () => {
      createWrapper();

      expect(findListbox().props('headerText')).toBe('Listbox header');
    });
  });

  describe('selection', () => {
    const statusRule = { field: 'status.name', operator: 'eq', value: 'In progress' };

    describe('when an action is selected', () => {
      beforeEach(() => {
        createWrapper({ props: { value: {} } });
      });

      it('emits input with the scoped action filter', async () => {
        const approvedFilter = createFilterMock(['approved']);
        await findListbox().vm.$emit('select', ['approved']);

        expect(wrapper.emitted('input')).toEqual([[approvedFilter]]);
      });
    });

    describe('when no action is selected', () => {
      beforeEach(() => {
        const approvedFilter = createFilterMock(['approved']);
        createWrapper({ props: { value: approvedFilter } });
      });

      it('drops the scope from the emitted value', async () => {
        await findListbox().vm.$emit('select', []);

        expect(wrapper.emitted('input')).toEqual([[{}]]);
      });
    });

    describe('when the scope has rules for other fields', () => {
      beforeEach(() => {
        createWrapper({
          props: { value: { [mockScope]: { rules: [statusRule] } } },
        });
      });

      it('keeps them when replacing its own rule', async () => {
        await findListbox().vm.$emit('select', ['approved']);

        expect(wrapper.emitted('input')).toEqual([
          [
            {
              [mockScope]: {
                rules: [{ field: mockField, operator: 'in', value: ['approved'] }, statusRule],
              },
            },
          ],
        ]);
      });

      it('keeps them when no action is selected', async () => {
        await findListbox().vm.$emit('select', []);

        expect(wrapper.emitted('input')).toEqual([[{ [mockScope]: { rules: [statusRule] } }]]);
      });
    });

    it('drops match, so all rules of the scope must match', async () => {
      createWrapper({ props: { value: { [mockScope]: { match: 'any', rules: [statusRule] } } } });

      await findListbox().vm.$emit('select', ['approved']);

      expect(wrapper.emitted('input')).toEqual([
        [
          {
            [mockScope]: {
              rules: [{ field: mockField, operator: 'in', value: ['approved'] }, statusRule],
            },
          },
        ],
      ]);
    });

    it('preserves other scopes when updating its own', async () => {
      createWrapper({ props: { value: { pipeline_hooks: { rules: [] } } } });

      await findListbox().vm.$emit('select', ['approved']);

      const approvedFilter = createFilterMock(['approved']);
      expect(wrapper.emitted('input')).toEqual([
        [{ pipeline_hooks: { rules: [] }, ...approvedFilter }],
      ]);
    });
  });

  describe('invalidFeedback', () => {
    describe('when no feedback is given', () => {
      beforeEach(() => {
        createWrapper();
      });

      it('keeps the form group and listbox valid', () => {
        expect(findFormGroup().attributes('invalid-feedback')).toBeUndefined();
        expect(findListbox().props('state')).toBe(true);
      });
    });

    describe('when feedback is given', () => {
      beforeEach(() => {
        createWrapper({ props: { invalidFeedback: 'Select at least one action.' } });
      });

      it('forwards the feedback message and marks the listbox invalid', () => {
        expect(findFormGroup().props('invalidFeedback')).toBe('Select at least one action.');
        expect(findListbox().props('state')).toBe(false);
      });
    });
  });
});
