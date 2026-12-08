import Vue from 'vue';
import VueApollo from 'vue-apollo';
import { parseAgentPresence } from '~/ai/agents_utils';
import createDefaultClient from '~/lib/graphql';
import { initVueApp } from '~/lib/utils/vue3compat/init_vue_app';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import AgentActorLine from 'ee/ai/shared/widgets/agent_actor_line.vue';
import {
  AGENT_ACTOR_LINE_PART_AUTHOR,
  AGENT_ACTOR_LINE_PART_SESSION,
} from 'ee/ai/shared/widgets/constants';
import mergeRequestAgentPresenceQuery from './queries/merge_request_agent_presence.query.graphql';

Vue.use(VueApollo);

export async function initMergeRequestAgentPresence() {
  const authorEl = document.querySelector('.js-mr-agent-author');

  if (!authorEl) return;

  const { projectPath, iid } = authorEl.dataset;
  const defaultClient = createDefaultClient();

  let data;

  try {
    ({ data } = await defaultClient.query({
      query: mergeRequestAgentPresenceQuery,
      variables: { fullPath: projectPath, iid },
    }));
  } catch (error) {
    Sentry.captureException(error);
    return;
  }

  const agentPresence = parseAgentPresence(data?.project?.mergeRequest?.agentPresence);

  if (!agentPresence) return;

  const {
    agentName,
    agentCatalogWebPath,
    sessionId,
    sessionWebPath,
    triggerSource,
    user,
    userPermissions,
  } = agentPresence;

  const apolloProvider = new VueApollo({ defaultClient });
  const props = {
    agentName,
    agentCatalogPath: agentCatalogWebPath ?? '',
    sessionId,
    user,
    triggerSource,
    canViewSession: Boolean(userPermissions?.readDuoWorkflow),
    sessionWebPath: sessionWebPath ?? '',
  };

  authorEl.closest('.merge-request-author-container')?.classList.add('is-agent-author');

  initVueApp({
    el: authorEl,
    name: 'MergeRequestAgentAuthorRoot',
    apolloProvider,
    component: AgentActorLine,
    props: { ...props, part: AGENT_ACTOR_LINE_PART_AUTHOR },
  });

  const sessionEl = document.querySelector('.js-mr-agent-session');

  if (!sessionEl) return;

  initVueApp({
    el: sessionEl,
    name: 'MergeRequestAgentSessionLinkRoot',
    apolloProvider,
    component: AgentActorLine,
    props: { ...props, part: AGENT_ACTOR_LINE_PART_SESSION },
  });
}
