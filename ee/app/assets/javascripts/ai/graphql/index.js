import VueApollo from 'vue-apollo';
import createDefaultClient from '~/lib/graphql';
import { duoChatApolloErrorLink } from '../duo_agentic_chat/observability/apollo_error_link';
import { isMaximizedVar, infoToggleStatesVar, agentSessionStatusVar, panelTitleVar } from './state';

export const setMaximized = (value) => {
  return isMaximizedVar(value);
};

export const toggleMaximized = () => {
  const current = isMaximizedVar();
  return isMaximizedVar(!current);
};

export const getInfoToggleVisible = (sessionId, context = 'default') => {
  const states = infoToggleStatesVar();
  const key = `${context}:${sessionId}`;
  return states[key] ?? false;
};

export const toggleInfoToggle = (sessionId, context = 'default') => {
  const states = infoToggleStatesVar();
  const key = `${context}:${sessionId}`;
  const newValue = !getInfoToggleVisible(sessionId, context);
  infoToggleStatesVar({
    ...states,
    [key]: newValue,
  });
  return newValue;
};

export const setAgentSessionStatus = (status) => {
  return agentSessionStatusVar(status);
};

export const setPanelTitle = (title) => {
  return panelTitleVar(title);
};

export const cacheConfig = {
  typePolicies: {
    Query: {
      fields: {
        isMaximized: {
          read() {
            return isMaximizedVar();
          },
        },
        infoToggleStates: {
          read() {
            return infoToggleStatesVar();
          },
        },
        agentSessionStatus: {
          read() {
            return agentSessionStatusVar();
          },
        },
        panelTitle: {
          read() {
            return panelTitleVar();
          },
        },
      },
    },
    // AiAdditionalContext.id is a discriminator constant (e.g. "page-context"),
    // not a unique row id — multiple messages legitimately carry context items
    // with the same id but distinct per-message metadata. Normalising by id
    // would collapse them into a single shared cache entry and let one
    // message's context overwrite another's.
    AiAdditionalContext: {
      keyFields: false,
    },
  },
};

export const createApolloProvider = () => {
  // `links` wires up automatic Sentry reporting for every GraphQL/network
  // error in the Duo panel (agentic and classic chat alike) -- see
  // duo_agentic_chat/observability/apollo_error_link.js. Queries and
  // mutations no longer need their own `error()` handler just to be
  // observable; only add one to react to a failure (e.g. show UI state).
  const defaultClient = createDefaultClient(
    {},
    {
      cacheConfig,
      links: [duoChatApolloErrorLink],
    },
  );

  return new VueApollo({ defaultClient });
};
