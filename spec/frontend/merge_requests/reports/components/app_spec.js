import Vue from 'vue';
import VueRouter from 'vue-router';
import Visibility from 'visibilityjs';
import { GlLoadingIcon } from '@gitlab/ui';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import setWindowLocation from 'helpers/set_window_location_helper';
import waitForPromises from 'helpers/wait_for_promises';
import createEventHub from '~/helpers/event_hub_factory';
import MRWidgetService from 'ee_else_ce/vue_merge_request_widget/services/mr_widget_service';
import { defaultClient } from '~/graphql_shared/issuable_client';
import App from '~/merge_requests/reports/components/app.vue';
import ReportsEmptyState from '~/merge_requests/reports/components/reports_empty_state.vue';
import routes from '~/merge_requests/reports/routes';
import { resetMergeRequestData } from '~/merge_requests/reports/merge_request_data';

jest.mock('ee_else_ce/vue_merge_request_widget/services/mr_widget_service', () => ({
  fetchInitialData: jest.fn().mockReturnValue(new Promise(() => {})),
}));

jest.mock('~/graphql_shared/issuable_client', () => ({ defaultClient: { subscribe: jest.fn() } }));

Vue.use(VueRouter);

describe('Merge request reports App component', () => {
  let wrapper;
  let subscriptionObserver;
  let subscriptionContext;
  let autoConfirm;
  const unsubscribe = jest.fn();

  const pushHeadPipeline = (headPipeline) =>
    subscriptionObserver.next({ data: { mergeRequestMergeStatusUpdated: { headPipeline } } });

  beforeEach(() => {
    autoConfirm = true;
    defaultClient.subscribe.mockImplementation(({ context }) => {
      subscriptionContext = context;

      return {
        subscribe: (observer) => {
          subscriptionObserver = observer;
          // ActionCable confirms asynchronously, after the subscription is created.
          if (autoConfirm)
            Promise.resolve()
              .then(() => context.onSubscriptionConfirmed())
              .catch(() => {});
          return { unsubscribe };
        },
      };
    });
  });

  const findSecurityScansProvider = () => wrapper.findComponent({ name: 'SecurityScansProvider' });
  const findSecurityNavItem = () => wrapper.findComponent({ name: 'SecurityNavItem' });
  const findCodeQualityProvider = () => wrapper.findComponent({ name: 'CodeQualityProvider' });
  const findCodeQualityNavItem = () => wrapper.findComponent({ name: 'CodeQualityNavItem' });
  const findAccessibilityProvider = () => wrapper.findComponent({ name: 'AccessibilityProvider' });
  const findAccessibilityNavItem = () => wrapper.findComponent({ name: 'AccessibilityNavItem' });
  const findTestSummaryProvider = () => wrapper.findComponent({ name: 'TestSummaryProvider' });
  const findTestSummaryNavItem = () => wrapper.findComponent({ name: 'TestSummaryNavItem' });
  const findTerraformNavItem = () => wrapper.findComponent({ name: 'TerraformNavItem' });
  const findLoadingIcon = () => wrapper.findComponent(GlLoadingIcon);
  const findKeepAlive = () => wrapper.findByTestId('keep-alive');
  const findRouterView = () => wrapper.findComponent({ name: 'RouterView' });
  const findEmptyState = () => wrapper.findComponent(ReportsEmptyState);
  const findSidebar = () => wrapper.find('aside');
  const findLiveRegion = () => wrapper.find('[role="status"]');

  const expectProvidersToExist = (exists) => {
    expect(findSecurityScansProvider().exists()).toBe(exists);
    expect(findCodeQualityProvider().exists()).toBe(exists);
    expect(findAccessibilityProvider().exists()).toBe(exists);
    expect(findTestSummaryProvider().exists()).toBe(exists);
  };

  const expectNavItemsToExist = (exists) => {
    expect(findSecurityNavItem().exists()).toBe(exists);
    expect(findCodeQualityNavItem().exists()).toBe(exists);
    expect(findAccessibilityNavItem().exists()).toBe(exists);
    expect(findTestSummaryNavItem().exists()).toBe(exists);
  };

  const mockNoPipeline = () => {
    MRWidgetService.fetchInitialData.mockResolvedValue({
      data: { current_user: {} },
    });
  };

  const mockPipeline = (active, data = {}) => {
    MRWidgetService.fetchInitialData.mockResolvedValue({
      data: {
        current_user: {},
        pipeline: {
          active,
          id: 1,
          iid: 1,
          path: '/gitlab-org/gitlab/-/pipelines/1',
          details: { status: {} },
        },
        ...data,
      },
    });
  };

  const codeQualityConfigured = { codequality_reports_path: 'codequality_reports.json' };
  const terraformConfigured = { terraform_reports_path: 'terraform_reports.json' };
  const accessibilityConfigured = { accessibility_report_path: 'accessibility_report.json' };
  const testSummaryConfigured = { test_reports_path: 'test_reports.json' };

  const emitSecurityScansChange = async (enabled) => {
    findSecurityScansProvider().vm.$emit('enabled-scans-change', enabled);
    await waitForPromises();
  };

  const createComponent = ({ initialRoute = '/', basePath = '', mrId = 1 } = {}) => {
    gl.mrWidgetData = {
      id: mrId,
      merge_request_cached_widget_path: '/',
      merge_request_widget_path: '/',
    };

    const router = new VueRouter({ mode: 'history', routes });
    router.push(initialRoute).catch(() => {});
    wrapper = shallowMountExtended(App, {
      router,
      provide: {
        projectPath: 'gitlab-org/gitlab',
        iid: '1',
        basePath,
      },
      stubs: {
        'keep-alive': {
          template: '<div data-testid="keep-alive"><slot /></div>',
        },
        SecurityScansProvider: {
          name: 'SecurityScansProvider',
          template: '<div><slot /></div>',
        },
        SecurityNavItem: {
          name: 'SecurityNavItem',
          template: '<div></div>',
        },
        LicenseComplianceProvider: {
          name: 'LicenseComplianceProvider',
          template: '<div><slot /></div>',
        },
        LicenseComplianceNavItem: {
          name: 'LicenseComplianceNavItem',
          template: '<div></div>',
        },
        CodeQualityProvider: {
          name: 'CodeQualityProvider',
          template: '<div><slot /></div>',
        },
        CodeQualityNavItem: {
          name: 'CodeQualityNavItem',
          template: '<div></div>',
        },
        AccessibilityProvider: {
          name: 'AccessibilityProvider',
          template: '<div><slot /></div>',
        },
        AccessibilityNavItem: {
          name: 'AccessibilityNavItem',
          template: '<div></div>',
        },
        TestSummaryProvider: {
          name: 'TestSummaryProvider',
          template: '<div><slot /></div>',
        },
        TestSummaryNavItem: {
          name: 'TestSummaryNavItem',
          template: '<div></div>',
        },
        MetricsProvider: {
          name: 'MetricsProvider',
          template: '<div><slot /></div>',
        },
        MetricsNavItem: {
          name: 'MetricsNavItem',
          template: '<div></div>',
        },
        TerraformProvider: {
          name: 'TerraformProvider',
          template: '<div><slot /></div>',
        },
        StatusChecksProvider: {
          name: 'StatusChecksProvider',
          template: '<div><slot /></div>',
        },
        StatusChecksNavItem: {
          name: 'StatusChecksNavItem',
          template: '<div></div>',
        },
        TerraformNavItem: {
          name: 'TerraformNavItem',
          template: '<div></div>',
        },
      },
    });
  };

  afterEach(() => {
    resetMergeRequestData();
    gl.mrWidgetData = {};
    window.mrTabs = undefined;
  });

  describe('when no MR data', () => {
    beforeEach(() => {
      createComponent();
    });

    it('shows loading icon', () => {
      expect(findLoadingIcon().exists()).toBe(true);
      expect(findEmptyState().exists()).toBe(false);
    });

    it('does not render router-view', () => {
      expect(findRouterView().exists()).toBe(false);
    });

    it('does not render providers', () => {
      expectProvidersToExist(false);
    });

    it('does not render nav items', () => {
      expectNavItemsToExist(false);
    });
  });

  describe('when no pipeline exists', () => {
    beforeEach(async () => {
      mockNoPipeline();
      createComponent();
      await waitForPromises();
    });

    it('shows the no pipeline empty state and hides the sidebar', () => {
      expect(findEmptyState().props('type')).toBe('no-pipeline');
      expect(findSidebar().isVisible()).toBe(false);
    });

    it('does not show loading icon', () => {
      expect(findLoadingIcon().exists()).toBe(false);
    });

    it('does not render router-view', () => {
      expect(findRouterView().exists()).toBe(false);
    });

    it('does not render providers', () => {
      expectProvidersToExist(false);
    });

    it('does not render nav items', () => {
      expectNavItemsToExist(false);
    });
  });

  describe('when pipeline is running', () => {
    beforeEach(async () => {
      mockPipeline(true);
      createComponent();
      await waitForPromises();
    });

    it('shows the running empty state with a link to the pipeline and hides the sidebar', () => {
      expect(findEmptyState().props()).toMatchObject({
        type: 'pipeline-running',
        pipelinePath: '/gitlab-org/gitlab/-/pipelines/1',
      });
      expect(findSidebar().isVisible()).toBe(false);
    });

    it('does not render router-view', () => {
      expect(findRouterView().exists()).toBe(false);
    });

    it('does not render providers', () => {
      expectProvidersToExist(false);
    });

    it('does not render nav items', () => {
      expectNavItemsToExist(false);
    });
  });

  describe('when pipeline is complete', () => {
    beforeEach(async () => {
      mockPipeline(false, {
        ...codeQualityConfigured,
        ...accessibilityConfigured,
        ...testSummaryConfigured,
      });
      createComponent();
      await waitForPromises();
      await emitSecurityScansChange(true);
    });

    it('renders router-view', () => {
      expect(findRouterView().exists()).toBe(true);
    });

    it('keeps the report view mounted so users do not re-fetch data when switching tabs', () => {
      expect(findKeepAlive().exists()).toBe(true);
      expect(findKeepAlive().findComponent({ name: 'RouterView' }).exists()).toBe(true);
    });

    it('does not show an empty state', () => {
      expect(findEmptyState().exists()).toBe(false);
    });

    it('does not show loading icon', () => {
      expect(findLoadingIcon().exists()).toBe(false);
    });

    it('renders providers', () => {
      expectProvidersToExist(true);
    });

    it('renders nav items', () => {
      expectNavItemsToExist(true);
    });

    it('navigates to the security scan route', () => {
      expect(wrapper.vm.$route.name).toBe('security-scan');
    });
  });

  describe('report configuration', () => {
    it('hides unconfigured nav items and navigates to the first configured report', async () => {
      mockPipeline(false, codeQualityConfigured);
      createComponent();
      await waitForPromises();
      await emitSecurityScansChange(false);

      expect(findSecurityNavItem().exists()).toBe(false);
      expect(findCodeQualityNavItem().exists()).toBe(true);
      expect(findAccessibilityNavItem().exists()).toBe(false);
      expect(findTestSummaryNavItem().exists()).toBe(false);
      expect(wrapper.vm.$route.name).toBe('code-quality');
    });

    it('shows the no reports empty state and hides the sidebar when nothing is configured', async () => {
      mockPipeline(false);
      createComponent();
      await waitForPromises();
      await emitSecurityScansChange(false);

      expectNavItemsToExist(false);
      expect(findEmptyState().props('type')).toBe('no-reports');
      expect(findSidebar().isVisible()).toBe(false);
      expect(findLiveRegion().attributes('aria-live')).toBe('polite');
      expect(findSecurityScansProvider().exists()).toBe(true);
      expect(wrapper.vm.$route.name).toBe('reports-root');
    });

    it('resets a deep-linked report URL when nothing is configured', async () => {
      mockPipeline(false);
      createComponent({ initialRoute: '/code-quality' });
      await waitForPromises();
      await emitSecurityScansChange(false);

      expect(wrapper.vm.$route.path).toBe('/');
      expect(findEmptyState().props('type')).toBe('no-reports');
    });

    it('shows the terraform nav item and navigates to it when only terraform is configured', async () => {
      mockPipeline(false, terraformConfigured);
      createComponent();
      await waitForPromises();
      await emitSecurityScansChange(false);

      expect(findTerraformNavItem().exists()).toBe(true);
      expect(wrapper.vm.$route.name).toBe('terraform');
    });

    it('shows the sidebar when a report is configured', async () => {
      mockPipeline(false, codeQualityConfigured);
      createComponent();
      await waitForPromises();
      await emitSecurityScansChange(false);

      expect(findSidebar().isVisible()).toBe(true);
      expect(findEmptyState().exists()).toBe(false);
    });

    it('keeps showing the loading icon until the security scan state is known', async () => {
      mockPipeline(false);
      createComponent();
      await waitForPromises();

      expect(findLoadingIcon().exists()).toBe(true);
      expect(findEmptyState().exists()).toBe(false);
    });

    it('does not navigate while the security scans state is unknown', async () => {
      mockPipeline(false, codeQualityConfigured);
      createComponent();
      await waitForPromises();

      expect(wrapper.vm.$route.path).toBe('/');
    });

    it('stays on a deep-linked report that is configured', async () => {
      mockPipeline(false, codeQualityConfigured);
      createComponent({ initialRoute: '/code-quality' });
      await waitForPromises();
      await emitSecurityScansChange(false);

      expect(wrapper.vm.$route.name).toBe('code-quality');
    });

    it('redirects a deep-linked report that is not configured to the first configured report', async () => {
      mockPipeline(false, codeQualityConfigured);
      createComponent({ initialRoute: '/security-scan' });
      await waitForPromises();
      await emitSecurityScansChange(false);

      expect(wrapper.vm.$route.name).toBe('code-quality');
    });

    it('syncs the route when the subscription reports the pipeline finished', async () => {
      mockPipeline(true);
      createComponent();
      await waitForPromises();

      mockPipeline(false);
      pushHeadPipeline({ id: 'gid://gitlab/Ci::Pipeline/1', active: false });
      await waitForPromises();
      await emitSecurityScansChange(true);

      expect(wrapper.vm.$route.name).toBe('security-scan');
    });

    it('does not navigate while another merge request tab is visible', async () => {
      window.mrTabs = { eventHub: createEventHub() };
      mockPipeline(false, codeQualityConfigured);
      createComponent({ basePath: '/gitlab-org/gitlab/-/merge_requests/1/reports' });
      setWindowLocation('/gitlab-org/gitlab/-/merge_requests/1');
      await waitForPromises();
      await emitSecurityScansChange(true);

      expect(wrapper.vm.$route.path).toBe('/');

      setWindowLocation('/gitlab-org/gitlab/-/merge_requests/1/reports');
      window.mrTabs.eventHub.$emit('MergeRequestTabChange', 'reports');
      await waitForPromises();

      expect(wrapper.vm.$route.name).toBe('security-scan');
    });
  });

  describe('MR data subscription', () => {
    const headPipeline = { id: 'gid://gitlab/Ci::Pipeline/1', active: true };

    it('subscribes first and loads the data once the subscription is confirmed', async () => {
      autoConfirm = false;
      mockPipeline(true);
      createComponent();
      await waitForPromises();

      expect(defaultClient.subscribe).toHaveBeenCalledWith(
        expect.objectContaining({ variables: { issuableId: 'gid://gitlab/MergeRequest/1' } }),
      );
      expect(MRWidgetService.fetchInitialData).not.toHaveBeenCalled();

      subscriptionContext.onSubscriptionConfirmed();
      await waitForPromises();

      expect(MRWidgetService.fetchInitialData).toHaveBeenCalledTimes(1);
    });

    describe('when the page prefetched the data at startup', () => {
      beforeEach(() => {
        gl.startup_calls = { '/': {} };
      });

      afterEach(() => {
        delete gl.startup_calls;
      });

      it('loads it before the subscription is confirmed', async () => {
        autoConfirm = false;
        mockPipeline(false);
        createComponent();
        await waitForPromises();

        expect(MRWidgetService.fetchInitialData).toHaveBeenCalledTimes(1);
      });

      it.each`
        description                   | mock                         | fetches
        ${'there is no pipeline'}     | ${() => mockNoPipeline()}    | ${2}
        ${'the pipeline is running'}  | ${() => mockPipeline(true)}  | ${2}
        ${'the pipeline is complete'} | ${() => mockPipeline(false)} | ${1}
      `(
        'loads $fetches time(s) in total once confirmed when $description',
        async ({ mock, fetches }) => {
          mock();
          createComponent();
          await waitForPromises();

          expect(MRWidgetService.fetchInitialData).toHaveBeenCalledTimes(fetches);
        },
      );
    });

    it.each`
      description                   | mock
      ${'there is no pipeline'}     | ${() => mockNoPipeline()}
      ${'the pipeline is running'}  | ${() => mockPipeline(true)}
      ${'the pipeline is complete'} | ${() => mockPipeline(false)}
    `('loads once and does not poll when $description', async ({ mock }) => {
      jest.useFakeTimers();
      mock();
      createComponent();
      await waitForPromises();

      jest.advanceTimersByTime(10 * 60 * 1000);
      await waitForPromises();

      expect(MRWidgetService.fetchInitialData).toHaveBeenCalledTimes(1);
    });

    it('refetches only when the head pipeline changes', async () => {
      mockPipeline(true);
      createComponent();
      await waitForPromises();

      pushHeadPipeline(headPipeline);
      pushHeadPipeline(headPipeline);
      await waitForPromises();

      expect(MRWidgetService.fetchInitialData).toHaveBeenCalledTimes(1);

      pushHeadPipeline({ ...headPipeline, active: false });
      await waitForPromises();

      expect(MRWidgetService.fetchInitialData).toHaveBeenCalledTimes(2);

      pushHeadPipeline({ id: 'gid://gitlab/Ci::Pipeline/2', active: true });
      await waitForPromises();

      expect(MRWidgetService.fetchInitialData).toHaveBeenCalledTimes(3);
    });

    it('fetches once more when the head pipeline changes during a request', async () => {
      mockPipeline(true);
      createComponent();
      await waitForPromises();

      let resolveRequest;
      MRWidgetService.fetchInitialData.mockReturnValueOnce(
        new Promise((resolve) => {
          resolveRequest = resolve;
        }),
      );

      pushHeadPipeline({ ...headPipeline, active: false });
      pushHeadPipeline({ id: 'gid://gitlab/Ci::Pipeline/2', active: true });
      await waitForPromises();

      expect(MRWidgetService.fetchInitialData).toHaveBeenCalledTimes(2);

      resolveRequest({ data: { current_user: {} } });
      await waitForPromises();

      expect(MRWidgetService.fetchInitialData).toHaveBeenCalledTimes(3);
    });

    it('refetches when the head pipeline changes back during a queued refetch', async () => {
      mockPipeline(true);
      createComponent();
      await waitForPromises();

      const response = (active) => ({
        data: { current_user: {}, pipeline: { active, id: 1, iid: 1, details: { status: {} } } },
      });
      let resolveFinished;
      let resolveRetried;
      MRWidgetService.fetchInitialData
        .mockReturnValueOnce(
          new Promise((resolve) => {
            resolveFinished = resolve;
          }),
        )
        .mockReturnValueOnce(
          new Promise((resolve) => {
            resolveRetried = resolve;
          }),
        );

      // The pipeline finishes, is retried while that refetch runs, and finishes again.
      pushHeadPipeline({ ...headPipeline, active: false });
      pushHeadPipeline(headPipeline);
      resolveFinished(response(false));
      await waitForPromises();
      mockPipeline(false);
      pushHeadPipeline({ ...headPipeline, active: false });
      resolveRetried(response(true));
      await waitForPromises();

      expect(MRWidgetService.fetchInitialData).toHaveBeenCalledTimes(4);
      expect(findEmptyState().exists()).toBe(false);
    });

    it('retries a failed head pipeline refetch on the next push', async () => {
      mockPipeline(true);
      createComponent();
      await waitForPromises();

      MRWidgetService.fetchInitialData.mockRejectedValueOnce(new Error());
      pushHeadPipeline({ ...headPipeline, active: false });
      await waitForPromises();

      expect(MRWidgetService.fetchInitialData).toHaveBeenCalledTimes(2);

      pushHeadPipeline({ ...headPipeline, active: false });
      await waitForPromises();

      expect(MRWidgetService.fetchInitialData).toHaveBeenCalledTimes(3);
    });

    it('loads again when ActionCable reconnects', async () => {
      mockPipeline(false);
      createComponent();
      await waitForPromises();

      subscriptionContext.onSubscriptionConfirmed();
      await waitForPromises();

      expect(MRWidgetService.fetchInitialData).toHaveBeenCalledTimes(2);
    });

    it('loads after 5 seconds when the subscription is never confirmed', async () => {
      jest.useFakeTimers();
      autoConfirm = false;
      mockPipeline(true);
      createComponent();
      await waitForPromises();

      jest.advanceTimersByTime(4999);
      await waitForPromises();

      expect(MRWidgetService.fetchInitialData).not.toHaveBeenCalled();

      jest.advanceTimersByTime(1);
      await waitForPromises();

      expect(MRWidgetService.fetchInitialData).toHaveBeenCalledTimes(1);
    });

    it.each`
      description                   | mock                         | fetches
      ${'the pipeline is running'}  | ${() => mockPipeline(true)}  | ${2}
      ${'the pipeline is complete'} | ${() => mockPipeline(false)} | ${1}
    `(
      'loads $fetches time(s) in total when the confirmation comes after 5 seconds and $description',
      async ({ mock, fetches }) => {
        jest.useFakeTimers();
        autoConfirm = false;
        mock();
        createComponent();
        jest.advanceTimersByTime(5000);
        await waitForPromises();

        subscriptionContext.onSubscriptionConfirmed();
        await waitForPromises();

        expect(MRWidgetService.fetchInitialData).toHaveBeenCalledTimes(fetches);
      },
    );

    it('retries a failed load once after 5 seconds', async () => {
      jest.useFakeTimers();
      mockNoPipeline();
      MRWidgetService.fetchInitialData.mockRejectedValueOnce(new Error());
      createComponent();
      await waitForPromises();

      expect(findLoadingIcon().exists()).toBe(true);

      jest.advanceTimersByTime(5000);
      await waitForPromises();

      expect(MRWidgetService.fetchInitialData).toHaveBeenCalledTimes(2);
      expect(findEmptyState().props('type')).toBe('no-pipeline');
    });

    it('skips the retry when a refetch queued during the failed load brought the data', async () => {
      jest.useFakeTimers();
      mockNoPipeline();
      let rejectLoad;
      let resolveRefetch;
      MRWidgetService.fetchInitialData
        .mockReturnValueOnce(
          new Promise((_resolve, reject) => {
            rejectLoad = reject;
          }),
        )
        .mockReturnValueOnce(
          new Promise((resolve) => {
            resolveRefetch = resolve;
          }),
        );
      createComponent();
      await waitForPromises();

      pushHeadPipeline(headPipeline);
      rejectLoad(new Error());
      await waitForPromises();
      resolveRefetch({ data: { current_user: {} } });
      await waitForPromises();
      jest.advanceTimersByTime(5000);
      await waitForPromises();

      expect(MRWidgetService.fetchInitialData).toHaveBeenCalledTimes(2);
      expect(findEmptyState().props('type')).toBe('no-pipeline');
    });

    describe('when the tab is hidden', () => {
      let onVisibilityChange;

      const show = async () => {
        Visibility.hidden.mockReturnValue(false);
        onVisibilityChange();
        await waitForPromises();
      };

      beforeEach(() => {
        jest.spyOn(Visibility, 'hidden').mockReturnValue(true);
        jest.spyOn(Visibility, 'change').mockImplementation((callback) => {
          onVisibilityChange = callback;
          return 1;
        });
        jest.spyOn(Visibility, 'unbind');
      });

      it('loads once the tab is shown', async () => {
        mockPipeline(true);
        createComponent();
        await waitForPromises();

        expect(MRWidgetService.fetchInitialData).not.toHaveBeenCalled();

        await show();

        expect(MRWidgetService.fetchInitialData).toHaveBeenCalledTimes(1);
      });

      describe('after the data has loaded', () => {
        beforeEach(async () => {
          mockPipeline(true);
          createComponent();
          await waitForPromises();
          await show();
          Visibility.hidden.mockReturnValue(true);
        });

        const finishPipeline = () => pushHeadPipeline({ ...headPipeline, active: false });
        const startPipeline = () =>
          pushHeadPipeline({ id: 'gid://gitlab/Ci::Pipeline/2', active: true });
        const reconnect = () => subscriptionContext.onSubscriptionConfirmed();

        it.each([
          ['the head pipeline changes', finishPipeline],
          ['ActionCable reconnects', reconnect],
          [
            'several updates and a reconnect',
            () => {
              finishPipeline();
              startPipeline();
              reconnect();
            },
          ],
        ])('refetches once when shown after %s', async (_description, update) => {
          update();
          await waitForPromises();

          expect(MRWidgetService.fetchInitialData).toHaveBeenCalledTimes(1);

          await show();

          expect(MRWidgetService.fetchInitialData).toHaveBeenCalledTimes(2);
        });

        it('does not fetch when shown with nothing changed', async () => {
          await show();

          expect(MRWidgetService.fetchInitialData).toHaveBeenCalledTimes(1);
        });

        it.each([
          ['a push', () => pushHeadPipeline({ id: 'gid://gitlab/Ci::Pipeline/2', active: false })],
          ['a reconnect', reconnect],
        ])(
          'does not load on show when a refetch queued before hiding follows %s',
          async (_description, update) => {
            Visibility.hidden.mockReturnValue(false);
            let resolveRequest;
            MRWidgetService.fetchInitialData.mockReturnValueOnce(
              new Promise((resolve) => {
                resolveRequest = resolve;
              }),
            );
            finishPipeline();
            startPipeline();
            Visibility.hidden.mockReturnValue(true);
            update();
            resolveRequest({ data: { current_user: {} } });
            await waitForPromises();

            expect(MRWidgetService.fetchInitialData).toHaveBeenCalledTimes(3);

            await show();

            expect(MRWidgetService.fetchInitialData).toHaveBeenCalledTimes(3);
          },
        );
      });

      describe('when the page prefetched the data at startup', () => {
        beforeEach(() => {
          gl.startup_calls = { '/': {} };
        });

        afterEach(() => {
          delete gl.startup_calls;
        });

        it('loads it at once and waits to be shown for the confirmation load', async () => {
          mockPipeline(true);
          createComponent();
          await waitForPromises();

          expect(MRWidgetService.fetchInitialData).toHaveBeenCalledTimes(1);

          await show();

          expect(MRWidgetService.fetchInitialData).toHaveBeenCalledTimes(2);
        });
      });

      it('stops listening on destroy', async () => {
        mockPipeline(true);
        createComponent();
        await waitForPromises();

        wrapper.destroy();

        expect(Visibility.unbind).toHaveBeenCalledWith(1);
      });
    });

    it('loads without subscribing when the page has no merge request id', async () => {
      mockPipeline(true);
      createComponent({ mrId: null });
      await waitForPromises();

      expect(defaultClient.subscribe).not.toHaveBeenCalled();
      expect(MRWidgetService.fetchInitialData).toHaveBeenCalledTimes(1);
    });

    it('unsubscribes on destroy', async () => {
      mockPipeline(true);
      createComponent();
      await waitForPromises();

      wrapper.destroy();

      expect(unsubscribe).toHaveBeenCalled();
    });
  });
});
