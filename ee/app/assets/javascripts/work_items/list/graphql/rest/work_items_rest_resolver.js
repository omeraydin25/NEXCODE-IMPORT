import * as Sentry from '~/sentry/sentry_browser_wrapper';
import { buildApiUrl } from '~/api/api_utils';
import axios from '~/lib/utils/axios_utils';
import { parseUrlPathname } from '~/lib/utils/url_utility';
import {
  mapFeaturesFromRestResponse as ceMapFeaturesFromRestResponse,
  mapWorkItemToGraphQL as ceMapWorkItemToGraphQL,
  parsePageInfo,
  isGroupNamespace,
} from '~/work_items/list/graphql/rest/work_items_rest_resolver';
import { MAX_MATCH_IDS } from '~/work_items/list/graphql/cache_updates';
import getWorkItemsAiSessionsQuery from '../get_work_items_ai_sessions.query.graphql';
import { convertGraphQLVarsToRestParams } from './rest_filter_params_mapper';

const NAMESPACES_PATH = '/api/:version/namespaces/:full_path/-/work_items';

const REST_HEALTH_STATUS_TO_GRAPHQL = {
  on_track: 'onTrack',
  needs_attention: 'needsAttention',
  at_risk: 'atRisk',
};

function mapStatusFeature(features) {
  const status = features?.status?.status;
  return {
    __typename: 'WorkItemWidgetStatus',
    status: status
      ? {
          id: status.id,
          name: status.name,
          category: status.category,
          color: status.color,
          description: status.description,
          iconName: status.icon_name,
          position: status.position,
          __typename: 'WorkItemStatus',
        }
      : null,
  };
}

function mapHealthStatusFeature(features) {
  const healthStatus = features?.health_status?.health_status;
  return {
    __typename: 'WorkItemWidgetHealthStatus',
    healthStatus: healthStatus
      ? (REST_HEALTH_STATUS_TO_GRAPHQL[healthStatus] ?? healthStatus)
      : null,
  };
}

function mapWeightFeature(features) {
  const weight = features?.weight?.weight;
  return {
    __typename: 'WorkItemWidgetWeight',
    weight: weight ?? null,
  };
}

function mapIterationFeature(features) {
  const iteration = features?.iteration?.iteration;
  return {
    __typename: 'WorkItemWidgetIteration',
    iteration: iteration
      ? {
          id: iteration.id ? `gid://gitlab/Iteration/${iteration.id}` : null,
          title: iteration.title,
          startDate: iteration.start_date ?? null,
          dueDate: iteration.due_date ?? null,
          webPath: iteration.web_url ? parseUrlPathname(iteration.web_url) : null, // eslint-disable-line local-rules/no-web-url
          iterationCadence: iteration.iteration_cadence
            ? {
                id: iteration.iteration_cadence.id
                  ? `gid://gitlab/Iterations::Cadence/${iteration.iteration_cadence.id}`
                  : null,
                title: iteration.iteration_cadence.title,
                __typename: 'IterationCadence',
              }
            : null,
          __typename: 'Iteration',
        }
      : null,
  };
}

function mapLinkedItemsFeature(features) {
  const linkedItemsData = features?.linked_items;
  return {
    __typename: 'WorkItemWidgetLinkedItems',
    blockingCount: linkedItemsData?.blocking_count ?? 0,
    blockedByCount: linkedItemsData?.blocked_by_count ?? 0,
  };
}

// REST leaves out feature keys the type doesn't support, so only map what it sends. Mapping a
// missing key gives an empty but truthy widget, and the cache policies merge, so it survives the
// detail query.
const EE_FEATURES = [
  { restKey: 'status', graphQLKey: 'status', map: mapStatusFeature },
  {
    restKey: 'health_status',
    graphQLKey: 'healthStatus',
    map: mapHealthStatusFeature,
  },
  { restKey: 'weight', graphQLKey: 'weight', map: mapWeightFeature },
  {
    restKey: 'iteration',
    graphQLKey: 'iteration',
    map: mapIterationFeature,
  },
  {
    restKey: 'linked_items',
    graphQLKey: 'linkedItems',
    map: mapLinkedItemsFeature,
  },
];

function mapEEFeaturesFromRestResponse(features) {
  return Object.fromEntries(
    EE_FEATURES.map(({ restKey, graphQLKey, map }) => [
      graphQLKey,
      features?.[restKey] ? map(features) : null,
    ]),
  );
}

function mapFeaturesFromRestResponse(features, itemNamespace) {
  return {
    ...ceMapFeaturesFromRestResponse(features, itemNamespace),
    ...mapEEFeaturesFromRestResponse(features),
    aiSession: null,
  };
}

function mapWorkItemToGraphQL(item) {
  // No shared namespace, so namespaces always come from the REST payload, as they did before.
  const ceWorkItem = ceMapWorkItemToGraphQL(item, {});
  const itemNamespace = ceWorkItem.namespace;

  return {
    ...ceWorkItem,
    features: mapFeaturesFromRestResponse(item.features, itemNamespace),
  };
}

// The REST API has no AI session data, so one batched GraphQL call fills it in per page.
// `no-cache` keeps it out of the namespace cache entries this resolver exists to avoid.
async function fetchLatestAiSessions({ client, fullPath, nodes }) {
  const ids = nodes.map((node) => node.id).slice(0, MAX_MATCH_IDS);

  if (!client || ids.length === 0) {
    return {};
  }

  try {
    const { data } = await client.query({
      query: getWorkItemsAiSessionsQuery,
      variables: { fullPath, ids },
      fetchPolicy: 'no-cache',
    });

    return Object.fromEntries(
      (data?.namespace?.workItems?.nodes ?? []).map((node) => [node.id, node.features?.aiSession]),
    );
  } catch (error) {
    // Cards just go without the badge, the board itself must still load.
    Sentry.captureException(error);
    return {};
  }
}

function withAiSession(node, sessionsById) {
  const session = sessionsById[node.id];

  if (!session?.agentPresence) {
    return node;
  }

  const { agentPresence, agentPresenceStatus, agentPresenceHumanStatus } = session;
  const widget = {
    __typename: 'WorkItemWidgetAiSession',
    agentPresence,
    agentPresenceStatus,
    agentPresenceHumanStatus,
  };

  return {
    ...node,
    features: { ...node.features, aiSession: widget },
  };
}

export async function workItemsRestResolver(
  namespace,
  args,
  { client, includeAiSessions = false } = {},
) {
  const { fullPath } = namespace;

  const restParams = convertGraphQLVarsToRestParams(args);

  restParams.set(
    'fields',
    'id,iid,global_id,title,title_html,state,created_at,updated_at,closed_at,reference,web_path,web_url,author,external_author,work_item_type,confidential,hidden,user_discussions_count,namespace',
  );
  restParams.set(
    'features',
    'labels,assignees,milestone,start_and_due_date,status,health_status,weight,iteration,hierarchy,linked_items,award_emoji,development',
  );

  if (!isGroupNamespace(namespace)) {
    restParams.set('include_archived', 'true');
  }

  const url = buildApiUrl(NAMESPACES_PATH).replace(':full_path', encodeURIComponent(fullPath));

  let response;
  try {
    response = await axios.get(url, { params: restParams });
  } catch (error) {
    Sentry.captureException(error);
    throw error;
  }

  const mappedNodes = (response.data ?? []).map((item) => mapWorkItemToGraphQL(item));
  const sessionsById = includeAiSessions
    ? await fetchLatestAiSessions({ client, fullPath, nodes: mappedNodes })
    : {};
  const nodes = mappedNodes.map((node) => withAiSession(node, sessionsById));
  const pageInfo = parsePageInfo(response.headers);
  return {
    __typename: 'WorkItemConnection',
    pageInfo,
    nodes,
  };
}

/**
 * Top-level @client resolver for Query.restWorkItems field (EE version).
 *
 * Wraps the EE workItemsRestResolver above to adapt the signature from:
 *   workItemsRestResolver(namespace, args)
 * to:
 *   restWorkItemsResolver(_, args, context)
 *
 * This isolates REST data under Query.restWorkItems instead of
 * Query.namespace(fullPath).workItems, preventing cache broadcast conflicts
 * where writes to namespace trigger unwanted resolver reruns.
 *
 * The namespace object passed downstream is a lightweight marker used solely
 * to decide whether to include archived projects. Real namespace data
 * (id, kind) comes from the REST API response itself.
 */
export async function restWorkItemsResolver(_, args, context) {
  const { fullPath, isGroup, includeAiSessions, ...restArgs } = args;

  const namespace = {
    fullPath,
    isGroup: Boolean(isGroup),
  };

  return workItemsRestResolver(namespace, restArgs, {
    client: context?.client,
    includeAiSessions,
  });
}
