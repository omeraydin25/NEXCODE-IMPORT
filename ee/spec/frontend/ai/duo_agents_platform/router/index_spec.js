import { createRouter } from 'ee/ai/duo_agents_platform/router';
import * as utils from 'ee/ai/duo_agents_platform/router/utils';
import {
  AI_CATALOG_AGENTS_ROUTE,
  AI_CATALOG_AGENTS_SHOW_ROUTE,
  AI_CATALOG_AGENTS_EDIT_ROUTE,
  AI_CATALOG_AGENTS_NEW_ROUTE,
  AI_CATALOG_AGENTS_DUPLICATE_ROUTE,
  AI_CATALOG_FOUNDATIONAL_AGENTS_SHOW_ROUTE,
  AI_CATALOG_FLOWS_ROUTE,
  AI_CATALOG_FLOWS_NEW_ROUTE,
  AI_CATALOG_FLOWS_SHOW_ROUTE,
  AI_CATALOG_FLOWS_EDIT_ROUTE,
  AI_CATALOG_FLOWS_DUPLICATE_ROUTE,
  AI_CATALOG_SKILLS_ROUTE,
  AI_CATALOG_SKILLS_SHOW_ROUTE,
} from 'ee/ai/catalog/router/constants';
import {
  AGENTS_PLATFORM_INDEX_ROUTE,
  MCP_SERVERS_INDEX_ROUTE,
  MCP_SERVERS_SHOW_ROUTE,
  SOFTWARE_FACTORY_ROUTE,
  AI_CATALOG_NAMESPACE_ROUTE,
  AI_CATALOG_VIEW_IN_SCOPE,
  AI_CATALOG_VIEW_DISCOVER,
} from 'ee/ai/duo_agents_platform/router/constants';
import AutomationsIndex from 'ee/ai/duo_agents_platform/pages/flow_triggers/index/automations_index.vue';
import FlowTriggersIndex from 'ee/ai/duo_agents_platform/pages/flow_triggers/index/flow_triggers_index.vue';

describe('Agents Platform Router', () => {
  let router;
  const baseRoute = '/test-project/-/agents';
  const id = 1;

  describe('when router is created', () => {
    beforeEach(() => {
      router = createRouter(baseRoute, 'project');
    });

    it('configures router with correct base path', () => {
      // Support Vue2 and Vue3
      expect(router.options.base || router.options.history?.base).toBe(baseRoute);
    });
  });

  describe('when router is created with custom base', () => {
    const customBase = '/custom-project/-/agents';

    beforeEach(() => {
      router = createRouter(customBase, 'group');
    });

    it('uses the custom base path', () => {
      // Support Vue2 and Vue3
      expect(router.options.base || router.options.history?.base).toBe(customBase);
    });
  });

  describe('namespace logic', () => {
    beforeEach(() => {
      jest.spyOn(utils, 'getNamespaceIndexComponent');
      router = createRouter(baseRoute, 'group');
    });

    it('calls getNamespaceIndexComponent with the namespace', () => {
      expect(utils.getNamespaceIndexComponent).toHaveBeenCalledWith('group');
    });
  });

  describe('triggers', () => {
    it('redirect to triggers base route when ID to edit does not exist', async () => {
      router = createRouter(baseRoute, 'project');
      await router.push('/triggers/invalid-id/edit');

      expect(router.currentRoute.path).toBe('/triggers');
    });

    describe('triggers new route', () => {
      it.each`
        createAiFlowTrigger | readAiCatalogThirdPartyFlow | createAiCatalogThirdPartyFlow | readAiCatalogFlow | expectedPath
        ${true}             | ${true}                     | ${false}                      | ${false}          | ${'/triggers/new'}
        ${true}             | ${false}                    | ${true}                       | ${false}          | ${'/triggers/new'}
        ${true}             | ${false}                    | ${false}                      | ${true}           | ${'/triggers/new'}
        ${true}             | ${false}                    | ${false}                      | ${false}          | ${'/triggers'}
        ${false}            | ${true}                     | ${true}                       | ${true}           | ${'/triggers'}
      `(
        'navigates to $expectedPath when createAiFlowTrigger=$createAiFlowTrigger, readAiCatalogThirdPartyFlow=$readAiCatalogThirdPartyFlow, createAiCatalogThirdPartyFlow=$createAiCatalogThirdPartyFlow, readAiCatalogFlow=$readAiCatalogFlow',
        async ({
          createAiFlowTrigger,
          readAiCatalogThirdPartyFlow,
          createAiCatalogThirdPartyFlow,
          readAiCatalogFlow,
          expectedPath,
        }) => {
          gon.abilities = {
            createAiFlowTrigger,
            readAiCatalogThirdPartyFlow,
            createAiCatalogThirdPartyFlow,
            readAiCatalogFlow,
          };
          router = createRouter(baseRoute, 'project');

          await router.push('/triggers/new');

          expect(router.currentRoute.path).toBe(expectedPath);
        },
      );
    });

    describe('triggers edit route', () => {
      it.each`
        updateAiFlowTrigger | expectedPath
        ${true}             | ${'/triggers/1/edit'}
        ${false}            | ${'/triggers'}
      `(
        'navigates to $expectedPath when updateAiFlowTrigger=$updateAiFlowTrigger',
        async ({ updateAiFlowTrigger, expectedPath }) => {
          gon.abilities = { updateAiFlowTrigger };
          router = createRouter(baseRoute, 'project');

          await router.push('/triggers/1/edit');

          expect(router.currentRoute.path).toBe(expectedPath);
        },
      );
    });

    describe('index route', () => {
      it.each`
        duoAutomations | component            | title
        ${true}        | ${AutomationsIndex}  | ${'Automations · Automate · GitLab'}
        ${false}       | ${FlowTriggersIndex} | ${'Triggers · Automate · GitLab'}
      `(
        'renders $component.name when duoAutomations=$duoAutomations',
        async ({ duoAutomations, component, title }) => {
          gon.features = { duoAutomations };
          document.title = 'Automate · GitLab';
          router = createRouter(baseRoute, 'project');

          await router.push('/triggers');

          expect(router.currentRoute.matched.at(-1).components.default).toBe(component);
          expect(document.title).toBe(title);
        },
      );
    });

    describe('automation route', () => {
      it.each`
        duoAutomations | path
        ${true}        | ${'/triggers/1'}
        ${false}       | ${'/agent-sessions'}
      `(
        'resolves /triggers/1 to $path when duoAutomations=$duoAutomations',
        async ({ duoAutomations, path }) => {
          gon.features = { duoAutomations };
          router = createRouter(baseRoute, 'project');

          await router.push('/triggers/1');

          expect(router.currentRoute.path).toBe(path);
        },
      );
    });
  });

  describe('agents', () => {
    beforeEach(() => {
      router = createRouter(baseRoute, 'project');
    });

    it('redirect to agents base route when path does not exist', async () => {
      await router.push('/agents/invalid');

      expect(router.currentRoute.path).toBe('/agents');
    });

    it('includes agents routes', () => {
      const { routes } = router.options;
      const agentsRoute = routes.find((route) => route.path === '/agents');

      expect(agentsRoute).toBeDefined();
    });

    describe('agents child routes', () => {
      it.each`
        testName              | path                         | expectedRouteName
        ${'agents index'}     | ${'/agents'}                 | ${AI_CATALOG_AGENTS_ROUTE}
        ${'agents new'}       | ${'/agents/new'}             | ${AI_CATALOG_AGENTS_NEW_ROUTE}
        ${'agents show'}      | ${`/agents/${id}`}           | ${AI_CATALOG_AGENTS_SHOW_ROUTE}
        ${'agents edit'}      | ${`/agents/${id}/edit`}      | ${AI_CATALOG_AGENTS_EDIT_ROUTE}
        ${'agents duplicate'} | ${`/agents/${id}/duplicate`} | ${AI_CATALOG_AGENTS_DUPLICATE_ROUTE}
      `('renders $testName child route', async ({ path, expectedRouteName }) => {
        await router.push(path);

        expect(router.currentRoute.name).toBe(expectedRouteName);
      });
    });
  });

  describe('When aiCatalogSyntheticFoundationalItems feature flag is on', () => {
    beforeEach(() => {
      gon.features = {
        aiCatalogSyntheticFoundationalItems: true,
      };
      router = createRouter(baseRoute, 'project');
    });

    it('renders foundational agents show route', async () => {
      await router.push('/foundational_agents/gitlab-duo-chat');

      expect(router.currentRoute.name).toBe(AI_CATALOG_FOUNDATIONAL_AGENTS_SHOW_ROUTE);
      expect(router.currentRoute.params.reference).toBe('gitlab-duo-chat');
    });

    it('redirects bare foundational agents path to agents route', async () => {
      await router.push('/flows');

      expect(router.currentRoute.name).toBe(AI_CATALOG_FLOWS_ROUTE);

      await router.push('/foundational_agents');

      expect(router.currentRoute.name).toBe(AI_CATALOG_AGENTS_ROUTE);
    });
  });

  describe('When aiCatalogSyntheticFoundationalItems feature flag is off', () => {
    beforeEach(() => {
      gon.features = {
        aiCatalogSyntheticFoundationalItems: false,
      };
      router = createRouter(baseRoute, 'project');
    });

    it('redirects foundational agents path to agents route', async () => {
      await router.push('/foundational_agents/gitlab-duo-chat');

      expect(router.currentRoute.name).toBe(AGENTS_PLATFORM_INDEX_ROUTE);
    });

    it('redirects bare foundational agents path to agents route', async () => {
      await router.push('/flows');

      expect(router.currentRoute.name).toBe(AI_CATALOG_FLOWS_ROUTE);

      await router.push('/foundational_agents');

      expect(router.currentRoute.name).toBe(AGENTS_PLATFORM_INDEX_ROUTE);
    });
  });

  describe('unified AI Catalog route', () => {
    describe('when aiCatalogUnifiedViews feature flag is on', () => {
      beforeEach(() => {
        gon.features = { aiCatalogUnifiedViews: true };
        router = createRouter(baseRoute, 'project');
      });

      it.each`
        path                 | expectedView
        ${'/'}               | ${AI_CATALOG_VIEW_IN_SCOPE}
        ${'/?view=unknown'}  | ${AI_CATALOG_VIEW_IN_SCOPE}
        ${'/?view=in_scope'} | ${AI_CATALOG_VIEW_IN_SCOPE}
        ${'/?view=discover'} | ${AI_CATALOG_VIEW_DISCOVER}
      `('navigates $path to the $expectedView view', async ({ path, expectedView }) => {
        // A fresh router already sits on `/`, so leave it first to trigger a real navigation.
        await router.push('/agents');
        await router.push(path);

        expect(router.currentRoute.name).toBe(AI_CATALOG_NAMESPACE_ROUTE);
        expect(router.currentRoute.query.view).toBe(expectedView);
      });

      it.each(['/agents', '/agents/1', '/foundational_agents/ref', '/flows', '/skills'])(
        'scopes the active sidebar item for %s to the AI Catalog item',
        async (path) => {
          gon.features = {
            aiCatalogUnifiedViews: true,
            aiCatalogSyntheticFoundationalItems: true,
            aiCatalogSkills: true,
          };
          router = createRouter(baseRoute, 'project');
          await router.push(path);

          expect(router.currentRoute.matched[0].meta.navScope).toBe(baseRoute);
        },
      );

      it.each(['/mcp-servers', '/mcp-servers/1'])(
        'keeps the MCP servers sidebar scope for %s',
        async (path) => {
          await router.push(path);

          expect(router.currentRoute.matched[0].meta.navScope).toBeUndefined();
        },
      );

      it('scopes the active sidebar item for the AI Catalog root to the AI Catalog item', async () => {
        await router.push('/agents');
        await router.push('/');

        expect(router.currentRoute.matched[0].meta.navScope).toBe(baseRoute);
      });

      it('preserves other query params when defaulting the view', async () => {
        await router.push('/?search=test');

        expect(router.currentRoute.query).toEqual({
          search: 'test',
          view: AI_CATALOG_VIEW_IN_SCOPE,
        });
      });

      it('replaces the history entry when defaulting the view', async () => {
        await router.push('/agents');
        const pushStateSpy = jest.spyOn(window.history, 'pushState');

        await router.push('/');

        expect(pushStateSpy).not.toHaveBeenCalled();
        expect(router.currentRoute.query.view).toBe(AI_CATALOG_VIEW_IN_SCOPE);
      });
    });

    describe('when aiCatalogUnifiedViews feature flag is off', () => {
      beforeEach(() => {
        gon.features = { aiCatalogUnifiedViews: false };
        router = createRouter(baseRoute, 'project');
      });

      it.each(['/', '/?view=discover'])('redirects %s to the sessions index', async (path) => {
        await router.push(path);

        expect(router.currentRoute.name).toBe(AGENTS_PLATFORM_INDEX_ROUTE);
      });

      it.each(['/agents', '/flows', '/mcp-servers'])(
        'keeps the default sidebar scope for %s',
        async (path) => {
          await router.push(path);

          expect(router.currentRoute.matched[0].meta.navScope).toBeUndefined();
        },
      );
    });
  });

  describe('flows routes', () => {
    it('includes flows routes', () => {
      router = createRouter(baseRoute, 'project');
      const { routes } = router.options;
      const flowsRoute = routes.find((route) => route.path === '/flows');

      expect(flowsRoute).toBeDefined();
    });

    it('redirect to flows base route when path does not exist', async () => {
      router = createRouter(baseRoute, 'project');
      await router.push('/flows/invalid');

      expect(router.currentRoute.path).toBe('/flows');
    });

    describe('flows child routes', () => {
      beforeEach(() => {
        router = createRouter(baseRoute, 'project');
      });

      it.each`
        testName             | path                        | expectedRouteName
        ${'flows index'}     | ${'/flows'}                 | ${AI_CATALOG_FLOWS_ROUTE}
        ${'flows new'}       | ${'/flows/new'}             | ${AI_CATALOG_FLOWS_NEW_ROUTE}
        ${'flows show'}      | ${`/flows/${id}`}           | ${AI_CATALOG_FLOWS_SHOW_ROUTE}
        ${'flows edit'}      | ${`/flows/${id}/edit`}      | ${AI_CATALOG_FLOWS_EDIT_ROUTE}
        ${'flows duplicate'} | ${`/flows/${id}/duplicate`} | ${AI_CATALOG_FLOWS_DUPLICATE_ROUTE}
      `('renders $testName child route', async ({ path, expectedRouteName }) => {
        await router.push(path);

        expect(router.currentRoute.name).toBe(expectedRouteName);
      });
    });
  });

  describe('skills routes', () => {
    describe('when aiCatalogSkills feature flag is on', () => {
      beforeEach(() => {
        gon.features = { aiCatalogSkills: true };
        router = createRouter(baseRoute, 'project');
      });

      it.each`
        testName          | path               | expectedRouteName
        ${'skills index'} | ${'/skills'}       | ${AI_CATALOG_SKILLS_ROUTE}
        ${'skills show'}  | ${`/skills/${id}`} | ${AI_CATALOG_SKILLS_SHOW_ROUTE}
      `('renders $testName child route', async ({ path, expectedRouteName }) => {
        await router.push(path);

        expect(router.currentRoute.name).toBe(expectedRouteName);
      });

      it('redirects to skills base route when path does not exist', async () => {
        await router.push('/skills/invalid');

        expect(router.currentRoute.path).toBe('/skills');
      });
    });

    describe('when aiCatalogSkills feature flag is off', () => {
      beforeEach(() => {
        gon.features = { aiCatalogSkills: false };
        router = createRouter(baseRoute, 'project');
      });

      it('redirects skills path to agent sessions', async () => {
        await router.push('/skills');

        expect(router.currentRoute.path).toBe('/agent-sessions');
      });
    });
  });

  describe('mcp-servers routes', () => {
    it('includes mcp-servers routes', () => {
      router = createRouter(baseRoute, 'project');
      const { routes } = router.options;
      const mcpServersRoute = routes.find((route) => route.path === '/mcp-servers');

      expect(mcpServersRoute).toBeDefined();
    });

    it.each`
      testName               | path                    | expectedRouteName
      ${'mcp-servers index'} | ${'/mcp-servers'}       | ${MCP_SERVERS_INDEX_ROUTE}
      ${'mcp-servers show'}  | ${`/mcp-servers/${id}`} | ${MCP_SERVERS_SHOW_ROUTE}
    `('renders $testName child route', async ({ path, expectedRouteName }) => {
      router = createRouter(baseRoute, 'project');
      await router.push(path);

      expect(router.currentRoute.name).toBe(expectedRouteName);
    });

    describe('index component selection based on namespace', () => {
      beforeEach(() => {
        jest.spyOn(utils, 'getMcpServersIndexComponent');
      });

      it('calls getMcpServersIndexComponent with the project namespace', () => {
        router = createRouter(baseRoute, 'project');
        expect(utils.getMcpServersIndexComponent).toHaveBeenCalledWith('project');
      });

      it('calls getMcpServersIndexComponent with the group namespace', () => {
        router = createRouter(baseRoute, 'group');
        expect(utils.getMcpServersIndexComponent).toHaveBeenCalledWith('group');
      });
    });
  });

  describe('software factory route', () => {
    describe.each`
      dapSoftwareFactory | updateAiFlowTrigger | namespace    | expectedRouteName
      ${true}            | ${true}             | ${'project'} | ${SOFTWARE_FACTORY_ROUTE}
      ${true}            | ${true}             | ${'group'}   | ${AGENTS_PLATFORM_INDEX_ROUTE}
      ${true}            | ${false}            | ${'project'} | ${AGENTS_PLATFORM_INDEX_ROUTE}
      ${false}           | ${true}             | ${'project'} | ${AGENTS_PLATFORM_INDEX_ROUTE}
    `(
      'when dapSoftwareFactory=$dapSoftwareFactory and updateAiFlowTrigger=$updateAiFlowTrigger in a $namespace',
      ({ dapSoftwareFactory, updateAiFlowTrigger, namespace, expectedRouteName }) => {
        beforeEach(async () => {
          gon.features = { dapSoftwareFactory };
          gon.abilities = { updateAiFlowTrigger };
          router = createRouter(baseRoute, namespace);
          await router.push('/software-factory');
        });

        it(`resolves to ${expectedRouteName}`, () => {
          expect(router.currentRoute.name).toBe(expectedRouteName);
        });
      },
    );
  });

  describe('catchall redirect', () => {
    it('adds the * redirect path as the last route', () => {
      router = createRouter(baseRoute, 'project');
      const { routes } = router.options;
      const lastRoute = routes[routes.length - 1];

      // In Vue3, the received result is "/:pathMatch(.*)*"
      expect(lastRoute.path.endsWith('*')).toBe(true);
      expect(lastRoute.redirect).toBe('/agent-sessions');
      expect(lastRoute.name).toBeUndefined();
    });
  });

  describe('beforeEach hook', () => {
    beforeEach(() => {
      jest.spyOn(utils, 'setPreviousRoute');
      router = createRouter(baseRoute, 'project');
    });

    it('calls setPreviousRoute when from route has a name', async () => {
      await router.push('/agents');
      await router.push('/agents/new');

      expect(utils.setPreviousRoute).toHaveBeenCalledWith(
        expect.objectContaining({
          name: AI_CATALOG_AGENTS_ROUTE,
        }),
      );
    });

    it('does not call setPreviousRoute when from route has no name', async () => {
      await router.push('/invalid-path');

      expect(utils.setPreviousRoute).not.toHaveBeenCalled();
    });
  });

  describe('afterEach hook - page titles', () => {
    const originalTitle = 'Automate · GitLab';

    beforeEach(() => {
      document.title = originalTitle;
      router = createRouter(baseRoute, 'project');
    });

    it('sets document title for agents route', async () => {
      await router.push('/agents');

      expect(document.title).toBe('Agents · Automate · GitLab');
    });

    it('sets document title for new agent route', async () => {
      await router.push('/agents/new');

      expect(document.title).toBe('New agent · Automate · GitLab');
    });

    it('sets document title for flows route', async () => {
      await router.push('/flows');

      expect(document.title).toBe('Flows · Automate · GitLab');
    });

    it('sets document title for new flow route', async () => {
      await router.push('/flows/new');

      expect(document.title).toBe('New flow · Automate · GitLab');
    });

    it('sets document title for triggers route', async () => {
      await router.push('/triggers');

      expect(document.title).toBe('Triggers · Automate · GitLab');
    });

    it('sets document title for mcp-servers route', async () => {
      await router.push('/mcp-servers');

      expect(document.title).toBe('MCP servers · Automate · GitLab');
    });

    it('sets document title for agent-sessions route', async () => {
      await router.push('/agent-sessions');

      expect(document.title).toBe('Sessions · Automate · GitLab');
    });

    it('does not set document title for flow routes with useId meta', async () => {
      await router.push('/flows');
      const titleAfterFlows = document.title;

      await router.push(`/flows/${id}`);

      expect(document.title).toBe(titleAfterFlows);
    });

    it('does not set document title for agent routes with useId meta', async () => {
      await router.push('/agents');
      const titleAfterAgents = document.title;

      await router.push(`/agents/${id}`);

      expect(document.title).toBe(titleAfterAgents);
    });
  });

  describe('item breadcrumb routes', () => {
    beforeEach(() => {
      gon.features = { aiCatalogSkills: true };
      // A group router has no sessions index component, so Vue Router warns on navigation.
      jest.spyOn(console, 'warn').mockImplementation(() => {});
    });

    afterEach(() => {
      gon.features = {};
    });

    // The breadcrumbs link an unnamed route through its indexRoute. Without it the link is the
    // route pattern, such as `/agents/:id(\\d+)`.
    it.each`
      namespace    | path
      ${'project'} | ${`/agents/${id}/edit`}
      ${'project'} | ${`/flows/${id}/edit`}
      ${'project'} | ${`/skills/${id}`}
      ${'group'}   | ${`/agents/${id}`}
      ${'group'}   | ${`/flows/${id}`}
      ${'group'}   | ${`/mcp-servers/${id}`}
    `('links the item crumb to the item for $path in a $namespace', async ({ namespace, path }) => {
      router = createRouter(baseRoute, namespace);
      await router.push(path);

      const itemRoute = router.currentRoute.matched.find((route) => route.meta.useId);
      expect(itemRoute.meta.indexRoute).toEqual(expect.any(String));

      const { href } = router.resolve({
        name: itemRoute.meta.indexRoute,
        params: router.currentRoute.params,
      });

      expect(href).toBe(`${baseRoute}${path.match(/^\/[\w-]+\/\d+/)[0]}`);
    });
  });
});
