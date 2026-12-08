import {
  SOFTWARE_FACTORY_STATE_IN_FACTORY,
  SOFTWARE_FACTORY_STATE_NOT_SENDABLE,
  SOFTWARE_FACTORY_STATE_SENDABLE,
  SOFTWARE_FACTORY_STATE_UNAVAILABLE,
} from 'ee/work_items/constants';
import workItemSoftwareFactoryQuery from './work_item_software_factory.query.graphql';

// The Send button and the Workplan widget share these options, so they send one request and
// read one cache entry. Expects a `workItemId` on the component.
export const workItemSoftwareFactoryQueryOptions = {
  query: workItemSoftwareFactoryQuery,
  variables() {
    return { id: this.workItemId };
  },
  // After a send, the cache holds `inFactory` from the mutation and `canSend` from before the
  // send, so `inFactory` comes first.
  update(data) {
    const softwareFactory = data.workItem?.features?.agentPlan?.softwareFactory;
    if (!softwareFactory) return SOFTWARE_FACTORY_STATE_UNAVAILABLE;
    if (softwareFactory.inFactory) return SOFTWARE_FACTORY_STATE_IN_FACTORY;

    return softwareFactory.canSend
      ? SOFTWARE_FACTORY_STATE_SENDABLE
      : SOFTWARE_FACTORY_STATE_NOT_SENDABLE;
  },
  // The response holds only `features.agentPlan.softwareFactory`, so an overwriting refetch
  // would drop the other features of the cached work item.
  refetchWritePolicy: 'merge',
};
