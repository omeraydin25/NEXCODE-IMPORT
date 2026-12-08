import { GlDisclosureDropdown, GlEmptyState, GlLoadingIcon, GlTab, GlTabs } from '@gitlab/ui';
import { shallowMount } from '@vue/test-utils';
import Vue from 'vue';
import VueApollo from 'vue-apollo';
import IterationReport from 'ee/iterations/components/iteration_report.vue';
import IterationReportTabs from 'ee/iterations/components/iteration_report_tabs.vue';
import TimeboxStatusBadge from 'ee/iterations/components/timebox_status_badge.vue';
import deleteIteration from 'ee/iterations/queries/destroy_iteration.mutation.graphql';
import query from 'ee/iterations/queries/iteration.query.graphql';
import createMockApollo from 'helpers/mock_apollo_helper';
import waitForPromises from 'helpers/wait_for_promises';
import { getIdFromGraphQLId } from '~/graphql_shared/utils';
import { NAMESPACE_GROUP, NAMESPACE_PROJECT } from '~/issues/constants';
import IterationTitle from 'ee/iterations/components/iteration_title.vue';
import { getIterationPeriod } from 'ee/iterations/utils';
import { formatDate } from '~/lib/utils/datetime_utility';
import { extendedWrapper } from 'helpers/vue_test_utils_helper';
import { renderGFM } from '~/behaviors/markdown/render_gfm';
import { destroyImageLightbox } from '~/behaviors/markdown/render_image_lightbox';
import {
  mockIterationNode,
  mockManualIterationNode,
  createMockGroupIterations,
  mockIterationNodeWithoutTitle,
  mockProjectIterations,
} from '../mock_data';

jest.mock('~/behaviors/markdown/render_gfm');
jest.mock('~/behaviors/markdown/render_image_lightbox');

const $router = {
  push: jest.fn(),
  currentRoute: {
    params: {
      iterationId: String(getIdFromGraphQLId(mockIterationNode.id)),
    },
  },
  resolve: jest.fn().mockReturnValue({ href: 'some-link' }),
};
const $toast = {
  show: jest.fn(),
};

describe('Iterations report', () => {
  let wrapper;
  let mockApollo;

  const defaultProps = {
    fullPath: 'gitlab-org',
    namespaceType: NAMESPACE_GROUP,
  };
  const labelsFetchPath = '/labels.json';

  const findTopbar = () => wrapper.findComponent({ ref: 'topbar' });
  const findHeading = () => wrapper.findComponent({ ref: 'heading' });
  const findDescription = () => wrapper.findByTestId('iteration-description');
  const findActionsDropdown = () => wrapper.findComponent(GlDisclosureDropdown);

  const findLoadingIcon = () => wrapper.findComponent(GlLoadingIcon);
  const findEmptyState = () => wrapper.findComponent(GlEmptyState);

  const mountComponent = ({
    props = defaultProps,
    mockQueryResponse = createMockGroupIterations(),
    iterationQueryHandler = jest.fn().mockResolvedValue(mockQueryResponse),
    deleteMutationResponse = { data: { iterationDelete: { errors: [] } } },
    deleteMutationMock = jest.fn().mockResolvedValue(deleteMutationResponse),
  } = {}) => {
    Vue.use(VueApollo);
    mockApollo = createMockApollo([
      [query, iterationQueryHandler],
      [deleteIteration, deleteMutationMock],
    ]);

    wrapper = extendedWrapper(
      shallowMount(IterationReport, {
        apolloProvider: mockApollo,
        propsData: props,
        provide: {
          fullPath: props.fullPath,
          groupPath: props.fullPath,
          cadencesListPath: '/groups/some-group/-/cadences',
          canCreateCadence: true,
          canEditCadence: true,
          namespaceType: props.namespaceType,
          canEditIteration: props.canEditIteration,
          hasScopedLabelsFeature: true,
          labelsFetchPath,
          previewMarkdownPath: '/markdown',
          noIssuesSvgPath: '/some.svg',
        },
        mocks: {
          $router,
          $toast,
        },
        stubs: {
          GlLoadingIcon,
          GlTab,
          GlTabs,
          IterationTitle,
        },
      }),
    );
  };

  describe('with mock apollo', () => {
    describe.each([
      [
        NAMESPACE_GROUP,
        'group-name',
        mockIterationNodeWithoutTitle,
        createMockGroupIterations(mockIterationNodeWithoutTitle),
      ],
      [
        NAMESPACE_GROUP,
        'group-name',
        mockIterationNode,
        createMockGroupIterations(mockIterationNode),
      ],
      [NAMESPACE_PROJECT, 'group-name/project-name', mockIterationNode, mockProjectIterations],
    ])(
      'when viewing an iteration in a %s',
      // eslint-disable-next-line max-params
      (namespaceType, fullPath, mockIteration, mockIterations) => {
        let iterationQueryHandler;

        beforeEach(() => {
          iterationQueryHandler = jest.fn().mockResolvedValue(mockIterations);

          mountComponent({
            props: {
              namespaceType,
              fullPath,
              iterationId: String(getIdFromGraphQLId(mockIteration.id)),
            },
            iterationQueryHandler,
          });
        });

        it('calls a query with correct parameters', () => {
          expect(iterationQueryHandler).toHaveBeenNthCalledWith(1, {
            fullPath,
            id: mockIteration.id,
            isGroup: namespaceType === NAMESPACE_GROUP,
          });
        });

        it('renders iteration dates optionally with title', async () => {
          await waitForPromises();

          expect(findHeading().text()).toContain(getIterationPeriod(mockIteration));

          if (mockIteration.title) expect(findHeading().text()).toContain(mockIteration.title);
        });

        it('renders an h1 only for projects', async () => {
          await waitForPromises();

          expect(
            wrapper.findByRole('heading', { level: 1, name: 'Iteration cadences' }).exists(),
          ).toBe(namespaceType === NAMESPACE_PROJECT);
        });
      },
    );
  });

  describe('delete iteration', () => {
    it('does not show delete option when iteration belongs to automatic cadence', async () => {
      mountComponent({
        props: { ...defaultProps, canEditIteration: true },
        mockQueryResponse: createMockGroupIterations(mockIterationNode),
      });

      await waitForPromises();

      expect(findActionsDropdown().props('items')).not.toContainEqual({
        action: expect.any(Function),
        text: 'Delete',
      });
    });

    it('shows delete option when iteration belongs to manual cadence', async () => {
      mountComponent({
        props: { ...defaultProps, canEditIteration: true },
        mockQueryResponse: createMockGroupIterations(mockManualIterationNode),
      });

      await waitForPromises();

      expect(findActionsDropdown().props('items')).toContainEqual({
        action: expect.any(Function),
        text: 'Delete',
      });
    });

    it('deletes iteration', async () => {
      mountComponent();

      wrapper.vm.deleteIteration();

      await waitForPromises();

      expect($router.push).toHaveBeenCalledWith('/');
      expect($toast.show).toHaveBeenCalledWith('The iteration has been deleted.');
    });

    it('shows error when delete fails', async () => {
      mountComponent({
        deleteMutationResponse: {
          data: {
            iterationDelete: {
              errors: [
                "upcoming/current iterations can't be deleted unless they are the last one in the cadence",
              ],
              __typename: 'IterationDeletePayload',
            },
          },
        },
      });

      wrapper.vm.deleteIteration();

      await waitForPromises();

      expect($router.push).not.toHaveBeenCalled();
    });

    it('shows error when delete rejects', async () => {
      mountComponent({
        deleteMutationMock: jest.fn().mockRejectedValue({
          data: {
            iterationDelete: {
              errors: [
                "upcoming/current iterations can't be deleted unless they are the last one in the cadence",
              ],
              __typename: 'IterationDeletePayload',
            },
          },
        }),
      });

      wrapper.vm.deleteIteration();

      await waitForPromises();

      expect($router.push).not.toHaveBeenCalled();
    });
  });

  describe('empty state', () => {
    it('shows empty state if no item loaded', async () => {
      mountComponent({
        iterationQueryHandler: jest.fn().mockResolvedValue({
          data: {
            group: {
              id: 'gid://gitlab/Group/1',
              iterations: {
                nodes: [],
              },
            },
          },
        }),
      });

      await waitForPromises();

      expect(findEmptyState().props('title')).toBe('Could not find iteration');
      expect(findHeading().exists()).toBe(false);
      expect(findDescription().exists()).toBe(false);
      expect(findActionsDropdown().exists()).toBe(false);
    });
  });

  describe('description markdown', () => {
    const editedDescriptionHtml = '<p>edited description</p>';

    const writeIterationToCache = (iteration) => {
      mockApollo.clients.defaultClient.cache.writeQuery({
        query,
        variables: {
          fullPath: defaultProps.fullPath,
          id: mockIterationNode.id,
          isGroup: true,
        },
        data: createMockGroupIterations(iteration).data,
      });
      jest.runOnlyPendingTimers();
    };

    beforeEach(() => {
      mountComponent({ mockQueryResponse: createMockGroupIterations(mockIterationNode) });
    });

    it('renders GFM on the description once the iteration loads', async () => {
      expect(renderGFM).not.toHaveBeenCalled();

      await waitForPromises();

      expect(renderGFM).toHaveBeenCalledTimes(1);
      expect(renderGFM).toHaveBeenCalledWith(findDescription().element);
    });

    it('renders GFM again when the description changes', async () => {
      await waitForPromises();
      renderGFM.mockClear();

      writeIterationToCache({ ...mockIterationNode, descriptionHtml: editedDescriptionHtml });
      await waitForPromises();

      expect(findDescription().html()).toContain(editedDescriptionHtml);
      expect(renderGFM).toHaveBeenCalledTimes(1);
      expect(renderGFM).toHaveBeenCalledWith(findDescription().element);
    });

    it('does not render GFM again when other iteration fields change', async () => {
      await waitForPromises();
      renderGFM.mockClear();

      writeIterationToCache({ ...mockIterationNode, title: 'renamed iteration' });
      await waitForPromises();

      expect(findHeading().text()).toContain('renamed iteration');
      expect(renderGFM).not.toHaveBeenCalled();
    });

    it('destroys the image lightbox of the description when unmounted', async () => {
      await waitForPromises();
      const descriptionElement = findDescription().element;

      wrapper.destroy();

      expect(destroyImageLightbox).toHaveBeenCalledWith(descriptionElement);
    });
  });

  describe('item loaded', () => {
    describe('user without edit permission', () => {
      beforeEach(async () => {
        mountComponent({
          iterationQueryHandler: jest
            .fn()
            .mockResolvedValue(createMockGroupIterations(mockIterationNode)),
        });

        await waitForPromises();
      });

      it('shows status and date in header', () => {
        const shortStartDate = formatDate(mockIterationNode.startDate, 'mmm d');

        expect(wrapper.findComponent(TimeboxStatusBadge).props('state')).toContain(
          mockIterationNode.state,
        );
        expect(findTopbar().text()).toContain(shortStartDate);
        expect(findTopbar().text()).toContain('Feb 10 – 17');
      });

      it('hides empty region and loading spinner', () => {
        expect(findLoadingIcon().exists()).toBe(false);
        expect(findEmptyState().exists()).toBe(false);
      });

      it('shows iteration dates', () => {
        expect(findHeading().text()).toContain(getIterationPeriod(mockIterationNode));
      });

      it('shows description', () => {
        expect(findDescription().text()).toContain(mockIterationNode.description);
      });

      it('hides actions dropdown', () => {
        expect(findActionsDropdown().exists()).toBe(false);
      });

      it('shows IterationReportTabs component', () => {
        const iterationReportTabs = wrapper.findComponent(IterationReportTabs);

        expect(iterationReportTabs.props()).toMatchObject({
          fullPath: defaultProps.fullPath,
          iterationId: mockIterationNode.id,
          labelsFetchPath,
          namespaceType: NAMESPACE_GROUP,
        });
      });
    });

    describe('actions dropdown to edit iteration', () => {
      describe.each`
        description                    | canEditIteration | namespaceType        | canEdit
        ${'has permissions'}           | ${true}          | ${NAMESPACE_GROUP}   | ${true}
        ${'has permissions'}           | ${true}          | ${NAMESPACE_PROJECT} | ${false}
        ${'does not have permissions'} | ${false}         | ${NAMESPACE_GROUP}   | ${false}
        ${'does not have permissions'} | ${false}         | ${NAMESPACE_PROJECT} | ${false}
      `(
        'when user $description and they are viewing an iteration within a $namespaceType',
        ({ canEdit, namespaceType, canEditIteration }) => {
          beforeEach(async () => {
            const mockQueryResponse = {
              [NAMESPACE_GROUP]: createMockGroupIterations(mockIterationNode),
              [NAMESPACE_PROJECT]: mockProjectIterations,
            }[namespaceType];

            mountComponent({
              props: {
                ...defaultProps,
                canEditIteration,
                namespaceType,
              },
              mockQueryResponse,
            });
            await waitForPromises();
          });

          it(`${canEditIteration ? 'is shown' : 'is hidden'}`, () => {
            expect(findActionsDropdown().exists()).toBe(canEdit);
          });
        },
      );
    });
  });
});
