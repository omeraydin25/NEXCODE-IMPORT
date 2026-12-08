import { getNewWorkItemSharedCache, setNewWorkItemCache } from '~/work_items/graphql/cache_utils';
import {
  CREATION_CONTEXT_LIST_ROUTE,
  WIDGET_TYPE_CUSTOM_FIELDS,
  WIDGET_TYPE_STATUS,
} from '~/work_items/constants';
import {
  getNewWorkItemAutoSaveKey,
  getNewWorkItemWidgetsAutoSaveKey,
  findStatusWidget,
} from '~/work_items/utils';
import workItemByIidQuery from '~/work_items/graphql/work_item_by_iid.query.graphql';
import waitForPromises from 'helpers/wait_for_promises';
import { createIssuableCache, expectCacheHit } from 'helpers/apollo_cache_helper';
import { setCurrentUser } from 'helpers/current_user_helper';
import {
  namespaceWorkItemTypesQueryResponse,
  customFieldsWidgetResponseFactory,
} from 'jest/work_items/mock_data';
import { getDraft } from '~/lib/utils/autosave';
import { updateNewWorkItemCache } from '~/work_items/graphql/resolvers';

describe('work items graphql cache utils', () => {
  const originalFeatures = window.gon.features;
  const fullPath = 'gitlab-org/gitlab';

  const taskWidgetDefinitions =
    namespaceWorkItemTypesQueryResponse.data?.namespace?.workItemTypes?.nodes
      ?.find((type) => type.name === 'Task')
      ?.widgetDefinitions.filter((definition) => definition.type !== WIDGET_TYPE_STATUS) || [];

  const statusDefinition = namespaceWorkItemTypesQueryResponse.data?.namespace?.workItemTypes?.nodes
    ?.find((type) => type.name === 'Task')
    ?.widgetDefinitions.find((definition) => definition.type === WIDGET_TYPE_STATUS);

  let cache;

  beforeEach(() => {
    window.gon.features = {};
    setCurrentUser();
    cache = createIssuableCache();
  });

  afterAll(() => {
    window.gon.features = originalFeatures;
  });

  describe('setNewWorkItemCache', () => {
    const variables = {
      fullPath: 'gitlab-org/gitlab-task-id',
      iid: 'new-work-item-iid',
    };

    const readWorkItem = () =>
      cache.readQuery({ query: workItemByIidQuery, variables })?.namespace?.workItem;

    beforeEach(async () => {
      await setNewWorkItemCache({
        fullPath,
        context: CREATION_CONTEXT_LIST_ROUTE,
        widgetDefinitions: [...taskWidgetDefinitions, statusDefinition],
        workItemType: 'Task',
        workItemTypeId: 'gid://gitlab/WorkItems::Type/5',
        workItemTypeIconName: 'work-item-task',
        cache,
      });

      await waitForPromises();
    });

    it('seeds the status widget with the default open status', () => {
      expect(findStatusWidget(readWorkItem()).status).toEqual(statusDefinition.defaultOpenStatus);
    });

    // The EE `WorkItemFeatures` fragment selects fields — `agentPlan.type` was the one that
    // shipped broken — whose widget definition is absent for types that do not support them.
    // Anything the seed misses makes this read incomplete and names the field.
    // Regression guard for https://gitlab.com/gitlab-org/gitlab/-/work_items/598491
    it('seeds a work item the detail query can read in full', () => {
      expectCacheHit(cache, { query: workItemByIidQuery, variables });
    });
  });

  describe('custom field drafts', () => {
    const keyArgs = {
      fullPath,
      context: CREATION_CONTEXT_LIST_ROUTE,
      workItemType: 'Task',
      relatedItemId: null,
    };
    const widgetsKey = getNewWorkItemWidgetsAutoSaveKey(keyArgs);
    const draftKey = getNewWorkItemAutoSaveKey(keyArgs);
    const numberField = customFieldsWidgetResponseFactory().customFieldValues[0];
    const buildField = (value) => ({ ...numberField, value });
    const definition = {
      __typename: 'WorkItemWidgetDefinitionCustomFields',
      type: WIDGET_TYPE_CUSTOM_FIELDS,
      customFieldValues: [buildField(null)],
    };
    const variables = {
      fullPath: 'gitlab-org/gitlab-task-id',
      iid: 'new-work-item-iid',
    };
    const seedOptions = {
      ...keyArgs,
      workItemTypeId: 'gid://gitlab/WorkItems::Type/5',
      workItemTypeIconName: 'work-item-task',
      widgetDefinitions: [
        ...taskWidgetDefinitions.filter(({ type }) => type !== WIDGET_TYPE_CUSTOM_FIELDS),
        statusDefinition,
        definition,
      ],
    };

    beforeEach(() => {
      localStorage.clear();
    });

    afterEach(() => {
      localStorage.clear();
    });

    it.each`
      scenario                                    | sharedValue  | typeValue    | expected
      ${'shared zero'}                            | ${0}         | ${undefined} | ${0}
      ${'shared zero over a type-specific value'} | ${0}         | ${123}       | ${0}
      ${'type-specific zero'}                     | ${undefined} | ${0}         | ${0}
      ${'shared nonzero over type-specific zero'} | ${123}       | ${0}         | ${123}
      ${'a negative fraction'}                    | ${-1.5}      | ${undefined} | ${-1.5}
      ${'an empty field'}                         | ${null}      | ${undefined} | ${null}
    `('restores $scenario', ({ sharedValue, typeValue, expected }) => {
      localStorage.setItem(
        `autosave/${widgetsKey}`,
        JSON.stringify({
          CUSTOM_FIELDS: {
            customFieldValues: sharedValue === undefined ? [] : [buildField(sharedValue)],
          },
        }),
      );
      if (typeValue !== undefined) {
        localStorage.setItem(
          `autosave/${draftKey}`,
          JSON.stringify({
            namespace: {
              workItem: {
                features: {
                  customFields: { customFieldValues: [buildField(typeValue)] },
                },
              },
            },
          }),
        );
      }

      const { features } = getNewWorkItemSharedCache({
        ...keyArgs,
        workItemAttributesWrapperOrder: [WIDGET_TYPE_CUSTOM_FIELDS],
        widgetDefinitions: [definition],
      });

      expect(features.customFields.customFieldValues[0].value).toBe(expected);
    });

    describe.each([0, 123])('with numeric %s saved by the draft resolver', (value) => {
      beforeEach(() => {
        setNewWorkItemCache({ ...seedOptions, cache });
        updateNewWorkItemCache(
          {
            ...keyArgs,
            customField: { id: numberField.customField.id, numberValue: value },
          },
          cache,
        );
      });

      it('preserves the numeric value in both saved drafts', () => {
        const widgets = JSON.parse(getDraft(widgetsKey));
        const draft = JSON.parse(getDraft(draftKey));
        expect(widgets.CUSTOM_FIELDS.customFieldValues[0].value).toBe(value);
        expect(draft.namespace.workItem.features.customFields.customFieldValues[0].value).toBe(
          value,
        );
      });

      it('restores the value into a fresh Apollo cache', () => {
        const restoredCache = createIssuableCache();
        setNewWorkItemCache({ ...seedOptions, cache: restoredCache });

        expectCacheHit(restoredCache, { query: workItemByIidQuery, variables });
        const restored = restoredCache.readQuery({ query: workItemByIidQuery, variables });
        expect(restored.namespace.workItem.features.customFields.customFieldValues[0].value).toBe(
          value,
        );
      });
    });

    describe('with a date saved by the draft resolver', () => {
      const dateField = customFieldsWidgetResponseFactory().customFieldValues.find(
        ({ customField }) => customField.fieldType === 'DATE',
      );
      const dateSeedOptions = {
        ...seedOptions,
        widgetDefinitions: [
          ...seedOptions.widgetDefinitions.filter(({ type }) => type !== WIDGET_TYPE_CUSTOM_FIELDS),
          { ...definition, customFieldValues: [{ ...dateField, value: null }] },
        ],
      };

      beforeEach(() => {
        setNewWorkItemCache({ ...dateSeedOptions, cache });
        updateNewWorkItemCache(
          { ...keyArgs, customField: { id: dateField.customField.id, dateValue: '2026-04-01' } },
          cache,
        );
      });

      it('saves the date in the draft', () => {
        const draft = JSON.parse(getDraft(draftKey));
        expect(draft.namespace.workItem.features.customFields.customFieldValues[0].value).toBe(
          '2026-04-01',
        );
      });
    });
  });
});
