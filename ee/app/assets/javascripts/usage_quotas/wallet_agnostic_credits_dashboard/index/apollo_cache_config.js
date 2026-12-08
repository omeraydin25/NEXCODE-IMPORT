export const usageBillingCacheConfig = {
  typePolicies: {
    Query: {
      fields: {
        // Both the overview and non-billable queries select subscriptionUsage with the same
        // args, so they share one un-normalized cache entry. Merge their partial results
        // instead of letting the later write replace the earlier one. The merge is shallow,
        // so nested fields like usersUsage would still be clobbered if ever selected partially.
        subscriptionUsage: {
          // merge:true overwrites the entry on a null write, dropping the other query's
          // fields. Keep the existing data on null; otherwise behave like merge:true.
          merge(existing, incoming, { mergeObjects }) {
            if (incoming == null) return existing ?? incoming;

            return mergeObjects(existing, incoming);
          },
        },
      },
    },
  },
};
