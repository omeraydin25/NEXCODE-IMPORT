import { statusStrategy } from 'ee/work_items/board/grouping/status_strategy';
import {
  buildStatus,
  buildStatusWidget,
  buildAllowedStatusesResponse,
  buildStatusWorkItemType,
  buildWorkItemNode,
  buildWorkItemTypesResponse,
} from 'jest/work_items/board/mock_data';
import namespaceWorkItemTypesQuery from '~/work_items/graphql/namespace_work_item_types.query.graphql';

describe('status grouping strategy', () => {
  const value = {
    id: 'gid://gitlab/Status/2',
    name: 'In progress',
    iconName: 'status-running',
    color: '#1f75cb',
    category: 'in_progress',
  };

  it('groups by the status property', () => {
    expect(statusStrategy.property).toBe('status');
  });

  it('has a human-readable label', () => {
    expect(statusStrategy.label).toBe('Status');
  });

  it('uses the namespace work item types query for its column values', () => {
    expect(statusStrategy.valuesQuery).toBe(namespaceWorkItemTypesQuery);
  });

  describe('extractValues', () => {
    it('returns the allowed statuses sorted by category', () => {
      const { data } = buildAllowedStatusesResponse([
        buildStatus(1, 'Cancelled', 'canceled'),
        buildStatus(2, 'Done', 'done'),
        buildStatus(3, 'Triage', 'triage'),
        buildStatus(4, 'In progress', 'in_progress'),
        buildStatus(5, 'To do', 'to_do'),
      ]);

      expect(statusStrategy.extractValues(data).map((status) => status.name)).toEqual([
        'Triage',
        'To do',
        'In progress',
        'Done',
        'Cancelled',
      ]);
    });

    it('returns an empty array when statuses are absent', () => {
      expect(statusStrategy.extractValues({})).toEqual([]);
      expect(statusStrategy.extractValues(undefined)).toEqual([]);
    });

    it('orders statuses within a category by their position in the lifecycle', () => {
      const inReview = buildStatus(1, 'In review', 'in_progress');
      const inDev = buildStatus(2, 'In dev', 'in_progress');
      const { data } = buildAllowedStatusesResponse([inDev, inReview]);

      expect(statusStrategy.extractValues(data).map((status) => status.name)).toEqual([
        'In dev',
        'In review',
      ]);
    });

    it('returns each status once when several types allow it', () => {
      const toDo = buildStatus(1, 'To do', 'to_do');
      const done = buildStatus(2, 'Done', 'done');
      const { data } = buildWorkItemTypesResponse([
        buildStatusWorkItemType([toDo, done], { id: 1, name: 'Issue' }),
        buildStatusWorkItemType([toDo], { id: 2, name: 'Task' }),
      ]);

      expect(statusStrategy.extractValues(data).map((status) => status.name)).toEqual([
        'To do',
        'Done',
      ]);
    });
  });

  describe('groupFilter', () => {
    it('filters the group work items by status name', () => {
      expect(statusStrategy.groupFilter(value)).toEqual({ status: { name: 'In progress' } });
    });
  });

  describe('itemValueId', () => {
    it('returns the work item status id', () => {
      const item = buildWorkItemNode(1, {
        features: { __typename: 'WorkItemFeatures', status: buildStatusWidget(value) },
      });

      expect(statusStrategy.itemValueId(item)).toBe('gid://gitlab/Status/2');
    });

    it('returns null when the item has no status widget', () => {
      const item = buildWorkItemNode(1, { features: { __typename: 'WorkItemFeatures' } });

      expect(statusStrategy.itemValueId(item)).toBeNull();
    });
  });

  describe('moveInput', () => {
    it('builds the status widget update input from the value id', () => {
      expect(statusStrategy.moveInput(value)).toEqual({
        statusWidget: { status: 'gid://gitlab/Status/2' },
      });
    });
  });

  describe('newItemDraft', () => {
    it('builds the status widgets-draft fragment from the column value', () => {
      expect(statusStrategy.newItemDraft(value)).toEqual({
        STATUS: { status: value },
      });
    });
  });

  describe('patchCard', () => {
    it('refreshes the status widget display fields in place', () => {
      const node = {
        features: {
          status: { status: { __typename: 'WorkItemStatusCustom', id: 'old', name: 'To do' } },
        },
      };

      statusStrategy.patchCard(node, value);

      expect(node.features.status.status).toEqual({
        __typename: 'WorkItemStatusCustom',
        id: 'gid://gitlab/Status/2',
        name: 'In progress',
        iconName: 'status-running',
        color: '#1f75cb',
        category: 'in_progress',
      });
    });

    it('does nothing when the node has no status widget', () => {
      const node = { features: {} };

      expect(() => statusStrategy.patchCard(node, value)).not.toThrow();
    });
  });

  describe('headerDecoration', () => {
    it('returns an icon decoration when the value has an icon', () => {
      expect(statusStrategy.headerDecoration(value)).toEqual({
        type: 'icon',
        name: 'status-running',
        color: '#1f75cb',
      });
    });

    it('returns no decoration when the value has no icon', () => {
      expect(statusStrategy.headerDecoration({ name: 'No icon' })).toEqual({ type: 'none' });
    });
  });

  it('uses the namespace work item types query as its gate query', () => {
    expect(statusStrategy.gateQuery).toBe(namespaceWorkItemTypesQuery);
  });

  describe('extractGateData', () => {
    const buildType = (id, name, allowedStatuses) => ({
      id,
      name,
      widgetDefinitions: [{ type: 'STATUS', allowedStatuses }],
    });

    it('maps each work item type id to its allowed statuses and collects the type names', () => {
      const allowed = [{ id: 'gid://gitlab/Status/2' }];
      const data = {
        namespace: {
          workItemTypes: {
            nodes: [
              buildType('type-1', 'Issue', allowed),
              { id: 'type-2', name: 'Epic', widgetDefinitions: [{ type: 'LABELS' }] },
            ],
          },
        },
      };

      expect(statusStrategy.extractGateData(data)).toEqual({
        allowedStatusesByTypeId: { 'type-1': allowed },
        typeNamesWithStatus: ['Issue'],
      });
    });

    it('returns empty gate data when types are absent (e.g. CE)', () => {
      const empty = { allowedStatusesByTypeId: {}, typeNamesWithStatus: [] };

      expect(statusStrategy.extractGateData({})).toEqual(empty);
      expect(statusStrategy.extractGateData(undefined)).toEqual(empty);
    });
  });

  describe('supportsWorkItemType', () => {
    const gateData = { typeNamesWithStatus: ['Issue'] };

    it('supports a type whose widgets include status', () => {
      expect(statusStrategy.supportsWorkItemType({ typeName: 'Issue', gateData })).toBe(true);
    });

    it('does not support a type without a status widget', () => {
      expect(statusStrategy.supportsWorkItemType({ typeName: 'Epic', gateData })).toBe(false);
    });

    it('does not support any type when there is no gate data yet', () => {
      expect(statusStrategy.supportsWorkItemType({ typeName: 'Issue', gateData: null })).toBe(
        false,
      );
    });
  });

  describe('isDropAllowed', () => {
    const gateData = { allowedStatusesByTypeId: { 'type-1': [{ id: 'gid://gitlab/Status/2' }] } };
    const item = { workItemType: { id: 'type-1' } };

    it('allows the drop when the value id is in the type allowed statuses', () => {
      expect(statusStrategy.isDropAllowed({ item, value, gateData })).toBe(true);
    });

    it('rejects the drop when the value id is not allowed for the type', () => {
      const other = { ...value, id: 'gid://gitlab/Status/99' };

      expect(statusStrategy.isDropAllowed({ item, value: other, gateData })).toBe(false);
    });

    it('allows the drop when there is no gate data (CE / not yet loaded)', () => {
      expect(statusStrategy.isDropAllowed({ item, value, gateData: null })).toBe(true);
    });

    it('allows the drop when the type has no recorded constraint', () => {
      expect(
        statusStrategy.isDropAllowed({
          item: { workItemType: { id: 'unknown' } },
          value,
          gateData,
        }),
      ).toBe(true);
    });
  });
});
