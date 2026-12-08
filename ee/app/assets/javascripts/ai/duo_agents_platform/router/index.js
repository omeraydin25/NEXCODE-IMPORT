import Vue from 'vue';
import VueRouter from 'vue-router';
import { s__ } from '~/locale';
import {
  AI_CATALOG_AGENTS_ROUTE,
  AI_CATALOG_AGENTS_SHOW_ROUTE,
  AI_CATALOG_AGENTS_NEW_ROUTE,
  AI_CATALOG_AGENTS_EDIT_ROUTE,
  AI_CATALOG_AGENTS_DUPLICATE_ROUTE,
  AI_CATALOG_FOUNDATIONAL_AGENTS_SHOW_ROUTE,
  AI_CATALOG_FLOWS_ROUTE,
  AI_CATALOG_FLOWS_SHOW_ROUTE,
  AI_CATALOG_FLOWS_NEW_ROUTE,
  AI_CATALOG_FLOWS_EDIT_ROUTE,
  AI_CATALOG_FLOWS_DUPLICATE_ROUTE,
  AI_CATALOG_SKILLS_ROUTE,
  AI_CATALOG_SKILLS_SHOW_ROUTE,
} from 'ee/ai/catalog/router/constants';
import {
  AI_CATALOG_TYPE_AGENT,
  AI_CATALOG_TYPE_FLOW,
  AI_CATALOG_TYPE_FOUNDATIONAL_AGENT,
  AI_CATALOG_TYPE_SKILL,
} from 'ee/ai/catalog/constants';
import AiCatalogItem from 'ee/ai/catalog/pages/ai_catalog_item.vue';
import AiCatalogItemNew from 'ee/ai/catalog/pages/ai_catalog_item_new.vue';
import AiCatalogItemDuplicate from 'ee/ai/catalog/pages/ai_catalog_item_duplicate.vue';
import AiCatalogItemShow from 'ee/ai/catalog/pages/ai_catalog_item_show.vue';
import AiCatalogItemEdit from 'ee/ai/catalog/pages/ai_catalog_item_edit.vue';
import AiCatalogMcpServer from 'ee/ai/catalog/pages/ai_catalog_mcp_server.vue';
import AiCatalogMcpServersShow from 'ee/ai/catalog/pages/ai_catalog_mcp_servers_show.vue';
import NestedRouteApp from '~/vue_shared/spa/components/router_view.vue';
import AgentsPlatformShow from '../pages/show/duo_agents_platform_show.vue';
import FlowTriggersIndex from '../pages/flow_triggers/index/flow_triggers_index.vue';
import AutomationsIndex from '../pages/flow_triggers/index/automations_index.vue';
import FlowTriggersNew from '../pages/flow_triggers/flow_triggers_new.vue';
import FlowTriggersEdit from '../pages/flow_triggers/flow_triggers_edit.vue';
import AiItemsIndex from '../pages/ai_items_index.vue';
import SoftwareFactoryPage from '../pages/software_factory/software_factory_page.vue';
import { SOFTWARE_FACTORY_TITLE } from '../pages/software_factory/constants';
import { AGENT_PLATFORM_PROJECT_PAGE } from '../constants';
import {
  AGENTS_PLATFORM_INDEX_ROUTE,
  AGENTS_PLATFORM_SHOW_ROUTE,
  FLOW_TRIGGERS_INDEX_ROUTE,
  FLOW_TRIGGERS_NEW_ROUTE,
  FLOW_TRIGGERS_EDIT_ROUTE,
  FLOW_TRIGGERS_SHOW_ROUTE,
  FLOW_TRIGGERS_GROUP_EDIT_ROUTE,
  MCP_SERVERS_INDEX_ROUTE,
  MCP_SERVERS_SHOW_ROUTE,
  SOFTWARE_FACTORY_ROUTE,
  AI_CATALOG_NAMESPACE_ROUTE,
  AI_CATALOG_VIEW_IN_SCOPE,
  AI_CATALOG_VIEWS,
} from './constants';
import { getNamespaceIndexComponent, getMcpServersIndexComponent, setPreviousRoute } from './utils';

Vue.use(VueRouter);

export const createRouter = (base, namespaceType) => {
  const baseTitle = document.title;
  const isProjectNamespace = namespaceType === AGENT_PLATFORM_PROJECT_PAGE;
  const automationsTitle = gon.features?.duoAutomations
    ? s__('DuoAgentsPlatform|Automations')
    : s__('DuoAgentsPlatform|Triggers');
  // With unified views, catalog routes highlight the single AI Catalog sidebar item, which links to the base.
  const aiCatalogNavMeta = gon.features?.aiCatalogUnifiedViews ? { navScope: base } : {};

  const router = new VueRouter({
    base,
    mode: 'history',
    routes: [
      {
        component: NestedRouteApp,
        path: '/agent-sessions',
        meta: {
          text: s__('DuoAgentsPlatform|Sessions'),
        },
        children: [
          {
            name: AGENTS_PLATFORM_INDEX_ROUTE,
            path: '',
            component: getNamespaceIndexComponent(namespaceType),
            meta: {
              title: s__('DuoAgentsPlatform|Sessions'),
            },
          },
          // Used as hardcoded path in
          // https://gitlab.com/gitlab-org/gitlab/-/blob/e9b59c5de32c6ce4e14665681afbf95cf001c044/ee/app/assets/javascripts/ai/components/duo_workflow_action.vue#L76.
          {
            name: AGENTS_PLATFORM_SHOW_ROUTE,
            path: ':id(\\d+)',
            component: AgentsPlatformShow,
            meta: {
              useId: true,
            },
          },
        ],
      },
      {
        component: NestedRouteApp,
        path: '/triggers',
        meta: {
          text: automationsTitle,
        },
        children: [
          {
            name: FLOW_TRIGGERS_INDEX_ROUTE,
            path: '',
            component: gon.features?.duoAutomations ? AutomationsIndex : FlowTriggersIndex,
            meta: {
              title: automationsTitle,
            },
          },
          ...(gon.abilities?.createAiFlowTrigger &&
          (gon.abilities?.readAiCatalogThirdPartyFlow ||
            gon.abilities?.createAiCatalogThirdPartyFlow ||
            gon.abilities?.readAiCatalogFlow)
            ? [
                {
                  name: FLOW_TRIGGERS_NEW_ROUTE,
                  path: 'new',
                  component: FlowTriggersNew,
                  meta: {
                    text: gon.features?.duoAutomations
                      ? s__('DuoAgentsPlatform|New automation')
                      : s__('DuoAgentsPlatform|New trigger'),
                  },
                },
              ]
            : [{ path: 'new', redirect: '/triggers' }]),
          ...(gon.features?.duoAutomations
            ? [
                {
                  name: FLOW_TRIGGERS_SHOW_ROUTE,
                  path: ':id(\\d+)',
                  component: AutomationsIndex,
                  meta: {
                    title: automationsTitle,
                  },
                },
              ]
            : []),
          ...(gon.abilities?.updateAiFlowTrigger
            ? [
                {
                  path: ':id(\\d+)/edit',
                  component: FlowTriggersEdit,
                  name: FLOW_TRIGGERS_EDIT_ROUTE,
                  meta: {
                    text: gon.features?.duoAutomations
                      ? s__('DuoAgentsPlatform|Edit automation')
                      : s__('DuoAgentsPlatform|Edit trigger'),
                    title: gon.features?.duoAutomations
                      ? s__('DuoAgentsPlatform|Edit automation')
                      : s__('DuoAgentsPlatform|Edit trigger'),
                  },
                },
              ]
            : []),
          {
            path: ':id/edit',
            redirect: '/triggers',
          },
        ],
      },
      {
        component: NestedRouteApp,
        path: '/agents',
        meta: {
          ...aiCatalogNavMeta,
          text: s__('AICatalog|Agents'),
        },
        children: [
          {
            name: AI_CATALOG_AGENTS_ROUTE,
            path: '',
            component: AiItemsIndex,
            meta: {
              title: s__('AICatalog|Agents'),
            },
            props: {
              itemType: AI_CATALOG_TYPE_AGENT,
            },
          },
          ...(isProjectNamespace
            ? [
                {
                  name: AI_CATALOG_AGENTS_NEW_ROUTE,
                  path: 'new',
                  component: AiCatalogItemNew,
                  meta: {
                    text: s__('AICatalog|New agent'),
                    title: s__('AICatalog|New agent'),
                  },
                  props: {
                    itemType: AI_CATALOG_TYPE_AGENT,
                  },
                },
                {
                  path: ':id(\\d+)',
                  component: AiCatalogItem,
                  props: { itemType: AI_CATALOG_TYPE_AGENT },
                  meta: {
                    useId: true,
                    indexRoute: AI_CATALOG_AGENTS_SHOW_ROUTE,
                  },
                  children: [
                    {
                      name: AI_CATALOG_AGENTS_SHOW_ROUTE,
                      path: '',
                      component: AiCatalogItemShow,
                    },
                    {
                      name: AI_CATALOG_AGENTS_EDIT_ROUTE,
                      path: 'edit',
                      component: AiCatalogItemEdit,
                      meta: {
                        text: s__('AICatalog|Edit agent'),
                      },
                    },
                    {
                      name: AI_CATALOG_AGENTS_DUPLICATE_ROUTE,
                      path: 'duplicate',
                      component: AiCatalogItemDuplicate,
                      meta: {
                        text: s__('AICatalog|Duplicate agent'),
                      },
                    },
                  ],
                },
              ]
            : [
                {
                  path: ':id(\\d+)',
                  component: AiCatalogItem,
                  props: { itemType: AI_CATALOG_TYPE_AGENT },
                  meta: {
                    useId: true,
                    indexRoute: AI_CATALOG_AGENTS_SHOW_ROUTE,
                  },
                  children: [
                    {
                      name: AI_CATALOG_AGENTS_SHOW_ROUTE,
                      path: '',
                      component: AiCatalogItemShow,
                    },
                  ],
                },
              ]),
          { path: '*', redirect: '/agents' },
        ],
      },
      ...(gon.features?.aiCatalogUnifiedViews
        ? [
            {
              component: NestedRouteApp,
              path: '/',
              meta: {
                ...aiCatalogNavMeta,
                text: s__('AICatalog|AI Catalog'),
              },
              children: [
                {
                  name: AI_CATALOG_NAMESPACE_ROUTE,
                  path: '',
                  component: AiItemsIndex,
                  meta: {
                    title: s__('AICatalog|AI Catalog'),
                  },
                },
              ],
            },
          ]
        : []),
      // FOUNDATIONAL AGENTS
      ...(gon.features?.aiCatalogSyntheticFoundationalItems
        ? [
            {
              component: NestedRouteApp,
              path: '/foundational_agents',
              meta: {
                ...aiCatalogNavMeta,
                title: s__('AICatalog|Agents'),
                text: s__('AICatalog|Agents'),
                indexRoute: AI_CATALOG_AGENTS_ROUTE,
              },
              children: [
                {
                  path: '',
                  redirect: { name: AI_CATALOG_AGENTS_ROUTE },
                },
                {
                  path: ':reference',
                  component: AiCatalogItem,
                  props: { itemType: AI_CATALOG_TYPE_FOUNDATIONAL_AGENT },
                  meta: {
                    useId: true,
                    indexRoute: AI_CATALOG_FOUNDATIONAL_AGENTS_SHOW_ROUTE,
                  },
                  children: [
                    {
                      name: AI_CATALOG_FOUNDATIONAL_AGENTS_SHOW_ROUTE,
                      path: '',
                      component: AiCatalogItemShow,
                    },
                  ],
                },
              ],
            },
          ]
        : []),
      {
        component: NestedRouteApp,
        path: '/flows',
        meta: {
          ...aiCatalogNavMeta,
          text: s__('AICatalog|Flows'),
        },
        children: [
          {
            name: AI_CATALOG_FLOWS_ROUTE,
            path: '',
            component: AiItemsIndex,
            meta: {
              title: s__('AICatalog|Flows'),
            },
            props: {
              itemType: AI_CATALOG_TYPE_FLOW,
            },
          },
          ...(isProjectNamespace
            ? [
                {
                  name: AI_CATALOG_FLOWS_NEW_ROUTE,
                  path: 'new',
                  component: AiCatalogItemNew,
                  meta: {
                    text: s__('AICatalog|New flow'),
                    title: s__('AICatalog|New flow'),
                  },
                  props: {
                    itemType: AI_CATALOG_TYPE_FLOW,
                  },
                },
                {
                  path: ':id(\\d+)',
                  component: AiCatalogItem,
                  props: { itemType: AI_CATALOG_TYPE_FLOW },
                  meta: {
                    useId: true,
                    indexRoute: AI_CATALOG_FLOWS_SHOW_ROUTE,
                  },
                  children: [
                    {
                      name: AI_CATALOG_FLOWS_SHOW_ROUTE,
                      path: '',
                      component: AiCatalogItemShow,
                    },
                    {
                      name: AI_CATALOG_FLOWS_EDIT_ROUTE,
                      path: 'edit',
                      component: AiCatalogItemEdit,
                      meta: {
                        text: s__('AICatalog|Edit flow'),
                      },
                    },
                    {
                      name: AI_CATALOG_FLOWS_DUPLICATE_ROUTE,
                      path: 'duplicate',
                      component: AiCatalogItemDuplicate,
                      meta: {
                        text: s__('AICatalog|Duplicate flow'),
                      },
                    },
                  ],
                },
              ]
            : [
                {
                  path: ':id(\\d+)',
                  component: AiCatalogItem,
                  props: { itemType: AI_CATALOG_TYPE_FLOW },
                  meta: {
                    useId: true,
                    indexRoute: AI_CATALOG_FLOWS_SHOW_ROUTE,
                  },
                  children: [
                    {
                      name: AI_CATALOG_FLOWS_SHOW_ROUTE,
                      path: '',
                      component: AiCatalogItemShow,
                    },
                    // Group triggers are only reachable through their flow, so the flow ID stays in the URL.
                    ...(gon.abilities?.updateAiFlowTrigger
                      ? [
                          {
                            name: FLOW_TRIGGERS_GROUP_EDIT_ROUTE,
                            path: 'triggers/:triggerId(\\d+)/edit',
                            component: FlowTriggersEdit,
                            meta: {
                              text: gon.features?.duoAutomations
                                ? s__('DuoAgentsPlatform|Edit automation')
                                : s__('DuoAgentsPlatform|Edit trigger'),
                              title: gon.features?.duoAutomations
                                ? s__('DuoAgentsPlatform|Edit automation')
                                : s__('DuoAgentsPlatform|Edit trigger'),
                            },
                          },
                        ]
                      : []),
                  ],
                },
              ]),
          { path: '*', redirect: '/flows' },
        ],
      },
      // SKILLS
      ...(gon.features?.aiCatalogSkills
        ? [
            {
              component: NestedRouteApp,
              path: '/skills',
              meta: {
                ...aiCatalogNavMeta,
                text: s__('AICatalog|Skills'),
              },
              children: [
                {
                  name: AI_CATALOG_SKILLS_ROUTE,
                  path: '',
                  component: AiItemsIndex,
                  props: { itemType: AI_CATALOG_TYPE_SKILL },
                  meta: {
                    title: s__('AICatalog|Skills'),
                  },
                },
                {
                  path: ':id(\\d+)',
                  component: AiCatalogItem,
                  props: { itemType: AI_CATALOG_TYPE_SKILL },
                  meta: {
                    useId: true,
                    indexRoute: AI_CATALOG_SKILLS_SHOW_ROUTE,
                  },
                  children: [
                    {
                      name: AI_CATALOG_SKILLS_SHOW_ROUTE,
                      path: '',
                      component: AiCatalogItemShow,
                    },
                  ],
                },
                { path: '*', redirect: '/skills' },
              ],
            },
          ]
        : []),
      {
        component: NestedRouteApp,
        path: '/mcp-servers',
        meta: {
          text: s__('AICatalog|MCP servers'),
        },
        children: [
          {
            name: MCP_SERVERS_INDEX_ROUTE,
            path: '',
            component: getMcpServersIndexComponent(namespaceType),
            meta: {
              title: s__('AICatalog|MCP servers'),
            },
          },
          {
            path: ':id(\\d+)',
            component: AiCatalogMcpServer,
            meta: {
              useId: true,
              indexRoute: MCP_SERVERS_SHOW_ROUTE,
            },
            children: [
              {
                name: MCP_SERVERS_SHOW_ROUTE,
                path: '',
                component: AiCatalogMcpServersShow,
              },
            ],
          },
        ],
      },
      ...(isProjectNamespace &&
      gon.features?.dapSoftwareFactory &&
      gon.abilities?.updateAiFlowTrigger
        ? [
            {
              name: SOFTWARE_FACTORY_ROUTE,
              path: '/software-factory',
              component: SoftwareFactoryPage,
              meta: {
                text: SOFTWARE_FACTORY_TITLE,
                title: SOFTWARE_FACTORY_TITLE,
              },
            },
          ]
        : []),
      // /automate route is currently empty, so we can't redirect there
      { path: '*', redirect: '/agent-sessions' },
    ],
  });

  router.beforeEach((to, from, next) => {
    if (from.name) {
      setPreviousRoute(from);
    }

    if (to.name === AI_CATALOG_NAMESPACE_ROUTE && !AI_CATALOG_VIEWS.includes(to.query.view)) {
      next({ ...to, query: { ...to.query, view: AI_CATALOG_VIEW_IN_SCOPE }, replace: true });
      return;
    }

    next();
  });

  router.afterEach((to) => {
    // Agent/flow pages handle their own titles in components to display item name
    const isItemPage = to.matched.some((route) => route.meta?.useId);

    if (!isItemPage && to.meta.title) {
      document.title = `${to.meta.title} · ${baseTitle}`;
    }
  });

  return router;
};
