export const latestNonClosedMergeRequest = (mergeRequests) =>
  (mergeRequests ?? []).filter((m) => m.state !== 'closed').at(-1);
