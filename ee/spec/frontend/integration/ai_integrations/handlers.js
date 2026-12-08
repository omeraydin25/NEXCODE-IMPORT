import { HttpResponse } from 'msw';

// The responses are built here, not from Rails fixtures. The state is kept so that a mutation
// changes what the next query returns, as it does on the server.
const GROUP_ID = 'gid://gitlab/Group/1';

export const LAST_SYNC = '2026-11-23T10:00:00Z';
export const REJECTED_KEY = 'sk-ant-rejected';
export const REJECTED_KEY_ERROR = 'The Compliance Access Key was rejected by Anthropic.';
export const ALREADY_SAVED_ERROR = 'Namespace has already been taken';
export const NOT_SAVED_ERROR = 'The group has no Anthropic Compliance integration.';

const state = { integration: null, savedKeys: [], queryCount: 0 };

export const setAiIntegration = (integration) => {
  state.integration = integration
    ? { enabled: true, disabledReason: null, lastSuccessfulSyncAt: LAST_SYNC, ...integration }
    : null;
};

export const resetAiIntegrationsState = () => {
  setAiIntegration(null);
  state.savedKeys = [];
  state.queryCount = 0;
};

export const getAiIntegration = () => state.integration;
export const getSavedKeys = () => state.savedKeys;
export const getQueryCount = () => state.queryCount;

const mutationResponse = (kind, error) =>
  HttpResponse.json({
    data: {
      [`anthropicComplianceIntegration${kind}`]: {
        __typename: `AnthropicComplianceIntegration${kind}Payload`,
        errors: error ? [error] : [],
        errorReason: error ? 'INVALID_KEY' : null,
      },
    },
  });

const saveKey = (apiKey) => {
  if (apiKey === REJECTED_KEY) return REJECTED_KEY_ERROR;

  state.savedKeys.push(apiKey);
  return null;
};

const OPERATION_HANDLERS = {
  getAnthropicComplianceIntegration: () => {
    state.queryCount += 1;

    return HttpResponse.json({
      data: {
        group: {
          __typename: 'Group',
          id: GROUP_ID,
          anthropicComplianceIntegration: state.integration && {
            __typename: 'AnthropicComplianceIntegration',
            ...state.integration,
          },
        },
      },
    });
  },
  createAnthropicComplianceIntegration: ({ apiKey }) => {
    const error = state.integration ? ALREADY_SAVED_ERROR : saveKey(apiKey);

    if (!error) setAiIntegration({ lastSuccessfulSyncAt: null });

    return mutationResponse('Create', error);
  },
  updateAnthropicComplianceIntegration: ({ apiKey, enabled }) => {
    let error = state.integration ? null : NOT_SAVED_ERROR;

    if (!error && apiKey !== undefined) error = saveKey(apiKey);

    if (!error && enabled !== undefined) {
      setAiIntegration({
        ...state.integration,
        enabled,
        disabledReason: enabled ? null : state.integration.disabledReason,
      });
    }

    return mutationResponse('Update', error);
  },
  deleteAnthropicComplianceIntegration: () => {
    const error = state.integration ? null : NOT_SAVED_ERROR;

    setAiIntegration(null);

    return mutationResponse('Delete', error);
  },
};

export function handleAiIntegrationsOperation({ operationName, variables }) {
  const handler = OPERATION_HANDLERS[operationName];

  return handler ? handler(variables) : null;
}
