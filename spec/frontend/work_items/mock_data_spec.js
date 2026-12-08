import { buildFeaturesTreeResponse, workItemHierarchyPaginatedTreeResponse } from './mock_data';

describe('work items mock data helpers', () => {
  describe('buildFeaturesTreeResponse', () => {
    const response = workItemHierarchyPaginatedTreeResponse;
    const { hierarchy } = response.data.workItem.features;
    const childIds = hierarchy.children.nodes.map((node) => node.id);

    let result;

    beforeEach(() => {
      result = buildFeaturesTreeResponse(response);
    });

    it('keeps only the hierarchy on `workItem.features`', () => {
      const { features } = result.data.workItem;

      expect(features).toEqual({ __typename: 'WorkItemFeatures', hierarchy: expect.any(Object) });
      expect(features.hierarchy.type).toBe('HIERARCHY');
    });

    it('preserves the paginated children under `features.hierarchy`', () => {
      const { children } = result.data.workItem.features.hierarchy;

      expect(children.nodes.map((node) => node.id)).toEqual(childIds);
      expect(children.pageInfo).toEqual(hierarchy.children.pageInfo);
    });

    it('gives every child node the full `features` shape', () => {
      const { nodes } = result.data.workItem.features.hierarchy.children;

      expect(nodes.length).toBeGreaterThan(0);
      nodes.forEach((node) => {
        expect(node.features).toHaveProperty('__typename', 'WorkItemFeatures');
        expect(node.features).toHaveProperty('assignees');
      });
    });

    it('does not mutate the source response', () => {
      expect(response.data.workItem.features.hierarchy).toBe(hierarchy);
      expect(hierarchy.children.nodes[0].features).not.toHaveProperty('assignees');
    });
  });
});
