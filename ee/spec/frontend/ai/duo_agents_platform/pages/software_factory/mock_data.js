// AI Catalog items, as the flow picker gets them. The project need not have enabled them.
export const mockCatalogFlows = [
  { id: 414, name: 'Developer flow', foundationalFlowReference: 'developer/v1' },
  { id: 415, name: 'Workplan flow', foundationalFlowReference: 'workplan/v1' },
  { id: 416, name: 'Custom flow', foundationalFlowReference: null },
];

export const validationMessage = (path, message, code = 'invalid_flow') => ({
  path,
  code,
  message,
  __typename: 'DapFactoryValidationMessage',
});

export const exampleConfiguration = `factory: "Project XYZ"

# Read by the flows of the factory, and by Sync.
status:
  triage: Start
  plan: Planning breakdown
  build: In dev
  review: In review
  ship: Done

stages:
  triage:
    start: automated
    flow: 412
    exit: automated
  plan:
    start: automated
    flow: 413
    exit: automated
  build:
    start: automated
    flow: 414
    exit: automated
    mark_merge_requests_ready: true
  review:
    start: automated
    exit: manual

# Read by the fix loop.
review:
  max_fix_runs: 3
`;
