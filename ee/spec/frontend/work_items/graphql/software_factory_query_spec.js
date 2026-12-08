import { workItemSoftwareFactoryQueryOptions } from 'ee/work_items/graphql/software_factory_query';
import { buildSoftwareFactoryResponse } from 'ee_jest/work_items/mock_data';

describe('workItemSoftwareFactoryQueryOptions', () => {
  describe('update', () => {
    const { update } = workItemSoftwareFactoryQueryOptions;

    it('returns the unavailable state when the response has no work item', () => {
      expect(update({ workItem: null })).toBe('UNAVAILABLE');
    });

    // The backend never returns `canSend` and `inFactory` both true. The cache holds both after
    // a send, until the refetch returns the new `canSend`.
    it.each`
      softwareFactory                         | state
      ${null}                                 | ${'UNAVAILABLE'}
      ${{ canSend: false, inFactory: false }} | ${'NOT_SENDABLE'}
      ${{ canSend: true, inFactory: false }}  | ${'SENDABLE'}
      ${{ canSend: false, inFactory: true }}  | ${'IN_FACTORY'}
      ${{ canSend: true, inFactory: true }}   | ${'IN_FACTORY'}
    `('returns $state for $softwareFactory', ({ softwareFactory, state }) => {
      expect(update(buildSoftwareFactoryResponse({ softwareFactory }).data)).toBe(state);
    });
  });

  it('sends the `workItemId` of the component as `id`', () => {
    expect(workItemSoftwareFactoryQueryOptions.variables.call({ workItemId: 'gid://1' })).toEqual({
      id: 'gid://1',
    });
  });
});
