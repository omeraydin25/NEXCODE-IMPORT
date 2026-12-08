import { mount, shallowMount } from '@vue/test-utils';
import Vue, { nextTick } from 'vue';
import VueApollo from 'vue-apollo';
import linkedPipelineResponse from 'test_fixtures/pipelines/pipeline_details_with_linked_pipelines.json';
import createMockApollo from 'helpers/mock_apollo_helper';
import waitForPromises from 'helpers/wait_for_promises';
import getPipelineDetails from 'shared_queries/pipelines/get_pipeline_details.query.graphql';
import {
  DOWNSTREAM,
  UPSTREAM,
  LAYER_VIEW,
  STAGE_VIEW,
} from '~/ci/pipeline_details/graph/constants';
import PipelineGraph from '~/ci/pipeline_details/graph/components/graph_component.vue';
import LinkedPipeline from '~/ci/pipeline_details/graph/components/linked_pipeline.vue';
import LinkedPipelinesColumn from '~/ci/pipeline_details/graph/components/linked_pipelines_column.vue';
import * as parsingUtils from '~/ci/pipeline_details/utils/parsing_utils';
import { LOAD_FAILURE } from '~/ci/pipeline_details/constants';

import { generateResponse, wrappedPipelineReturn } from '../mock_data';

const { upstream, downstream } = linkedPipelineResponse.data.project.pipeline;
const processedPipeline = generateResponse(linkedPipelineResponse, upstream.project.fullPath);
const crossProjectPipeline = processedPipeline.downstream.find(({ multiproject }) => multiproject);
const sameProjectPipeline = processedPipeline.downstream.find(({ multiproject }) => !multiproject);

const mockPermissions = {
  [processedPipeline.id]: { updatePipeline: true },
  [crossProjectPipeline.id]: { updatePipeline: true },
  [sameProjectPipeline.id]: { updatePipeline: false },
};

const mockPipelineDetails = ({ usesNeeds = true } = {}) =>
  jest.fn().mockImplementation(({ projectPath, iid }) => {
    const { id, project } = [upstream, ...downstream.nodes].find(
      (pipeline) => pipeline.project.fullPath === projectPath && pipeline.iid === iid,
    );
    const templateProject = wrappedPipelineReturn.data.project;

    return Promise.resolve({
      data: {
        project: {
          ...templateProject,
          id: project.id,
          pipeline: { ...templateProject.pipeline, id, iid, usesNeeds },
        },
      },
    });
  });

describe('Linked Pipelines Column', () => {
  const defaultProps = {
    columnTitle: 'Downstream',
    linkedPipelines: processedPipeline.downstream,
    showLinks: false,
    type: DOWNSTREAM,
    viewType: STAGE_VIEW,
    configPaths: {
      metricsPath: '',
      graphqlResourceEtag: 'this/is/a/path',
    },
    userPermissions: mockPermissions,
  };

  let wrapper;
  const findLinkedColumnTitle = () => wrapper.find('[data-testid="linked-column-title"]');
  const findLinkedPipelineElements = () => wrapper.findAllComponents(LinkedPipeline);
  const findLinkedPipeline = (id) =>
    findLinkedPipelineElements().wrappers.find((pipeline) => pipeline.props('pipeline').id === id);
  const findPipelineGraph = () => wrapper.findComponent(PipelineGraph);
  const findExpandButton = () => wrapper.find('[data-testid="expand-pipeline-button"]');

  Vue.use(VueApollo);

  const createComponent = ({ apolloProvider, mountFn = shallowMount, props = {} } = {}) => {
    wrapper = mountFn(LinkedPipelinesColumn, {
      apolloProvider,
      propsData: {
        ...defaultProps,
        ...props,
      },
    });
  };

  const createComponentWithApollo = ({
    mountFn = shallowMount,
    getPipelineDetailsHandler = mockPipelineDetails(),
    props = {},
  } = {}) => {
    const requestHandlers = [[getPipelineDetails, getPipelineDetailsHandler]];

    const apolloProvider = createMockApollo(requestHandlers);
    createComponent({ apolloProvider, mountFn, props });
  };

  describe('it renders correctly', () => {
    beforeEach(() => {
      createComponentWithApollo();
    });

    it('renders the pipeline title', () => {
      expect(findLinkedColumnTitle().text()).toBe(defaultProps.columnTitle);
    });

    it('renders the correct number of linked pipelines', () => {
      expect(findLinkedPipelineElements()).toHaveLength(defaultProps.linkedPipelines.length);
    });
  });

  describe('job hover', () => {
    it('passes the hovered job name to the linked pipelines', () => {
      createComponentWithApollo({ props: { jobHovered: 'trigger_job' } });

      expect(findLinkedPipelineElements().at(0).props('jobHovered')).toBe('trigger_job');
    });
  });

  describe('click action', () => {
    const clickExpandButton = async () => {
      await findExpandButton().trigger('click');
      await waitForPromises();
    };

    describe('layer type rendering', () => {
      let layersFn;

      beforeEach(() => {
        layersFn = jest.spyOn(parsingUtils, 'listByLayers');
        createComponentWithApollo({ mountFn: mount });
      });

      it('calls listByLayers only once no matter how many times view is switched', async () => {
        expect(layersFn).not.toHaveBeenCalled();
        await clickExpandButton();
        await wrapper.setProps({ viewType: LAYER_VIEW });
        await nextTick();
        expect(layersFn).toHaveBeenCalledTimes(1);
        await wrapper.setProps({ viewType: STAGE_VIEW });
        await wrapper.setProps({ viewType: LAYER_VIEW });
        await wrapper.setProps({ viewType: STAGE_VIEW });
        expect(layersFn).toHaveBeenCalledTimes(1);
      });
    });

    describe('when graph does not use needs', () => {
      beforeEach(() => {
        createComponentWithApollo({
          props: {
            viewType: LAYER_VIEW,
          },
          getPipelineDetailsHandler: mockPipelineDetails({ usesNeeds: false }),
          mountFn: mount,
        });
      });

      it('shows the stage view, even when the main graph view type is layers', async () => {
        await clickExpandButton();
        expect(findPipelineGraph().props('viewType')).toBe(STAGE_VIEW);
      });
    });

    describe('downstream', () => {
      describe('when successful', () => {
        beforeEach(() => {
          createComponentWithApollo({ mountFn: mount });
        });

        it('toggles the pipeline visibility', async () => {
          expect(findPipelineGraph().exists()).toBe(false);
          await clickExpandButton();
          expect(findPipelineGraph().exists()).toBe(true);
          await clickExpandButton();
          expect(findPipelineGraph().exists()).toBe(false);
        });
      });

      describe('on error', () => {
        beforeEach(() => {
          createComponentWithApollo({
            mountFn: mount,
            getPipelineDetailsHandler: jest.fn().mockRejectedValue(new Error('GraphQL error')),
          });
        });

        it('emits the error', async () => {
          await clickExpandButton();
          expect(wrapper.emitted().error).toEqual([[{ type: LOAD_FAILURE, skipSentry: true }]]);
        });

        it('does not show the pipeline', async () => {
          expect(findPipelineGraph().exists()).toBe(false);
          await clickExpandButton();
          expect(findPipelineGraph().exists()).toBe(false);
        });
      });
    });

    describe('upstream', () => {
      const upstreamProps = {
        columnTitle: 'Upstream',
        linkedPipelines: processedPipeline.upstream,
        type: UPSTREAM,
      };

      describe('when successful', () => {
        beforeEach(() => {
          createComponentWithApollo({
            mountFn: mount,
            props: upstreamProps,
          });
        });

        it('toggles the pipeline visibility', async () => {
          expect(findPipelineGraph().exists()).toBe(false);
          await clickExpandButton();
          expect(findPipelineGraph().exists()).toBe(true);
          await clickExpandButton();
          expect(findPipelineGraph().exists()).toBe(false);
        });
      });

      describe('on error', () => {
        beforeEach(() => {
          createComponentWithApollo({
            mountFn: mount,
            getPipelineDetailsHandler: jest.fn().mockRejectedValue(new Error('GraphQL error')),
            props: upstreamProps,
          });
        });

        it('emits the error', async () => {
          await clickExpandButton();
          expect(wrapper.emitted().error).toEqual([[{ type: LOAD_FAILURE, skipSentry: true }]]);
        });

        it('does not show the pipeline', async () => {
          expect(findPipelineGraph().exists()).toBe(false);
          await clickExpandButton();
          expect(findPipelineGraph().exists()).toBe(false);
        });
      });
    });
  });

  describe('permissions handling', () => {
    const clickExpandButton = async () => {
      await findExpandButton().trigger('click');
      await waitForPromises();
    };

    describe('when permissions are provided via props', () => {
      beforeEach(() => {
        createComponentWithApollo({
          mountFn: mount,
          props: {
            userPermissions: mockPermissions,
          },
        });
      });

      it('passes correct permissions to each linked pipeline', () => {
        expect(findLinkedPipeline(crossProjectPipeline.id).props('userPermissions')).toEqual({
          updatePipeline: true,
        });
        expect(findLinkedPipeline(sameProjectPipeline.id).props('userPermissions')).toEqual({
          updatePipeline: false,
        });
      });

      it('passes the entire userPermissions object to the expanded pipeline graph', async () => {
        await clickExpandButton();

        expect(findPipelineGraph().props('userPermissions')).toEqual(mockPermissions);
      });
    });

    describe('when permissions are not provided', () => {
      beforeEach(() => {
        createComponentWithApollo({
          mountFn: mount,
          props: {
            userPermissions: {},
          },
        });
      });

      it('passes empty permissions to linked pipelines', () => {
        expect(findLinkedPipeline(crossProjectPipeline.id).props('userPermissions')).toEqual({});
        expect(findLinkedPipeline(sameProjectPipeline.id).props('userPermissions')).toEqual({});
      });
    });
  });

  describe('multiple pipeline expansion', () => {
    let getPipelineDetailsHandler;

    beforeEach(() => {
      getPipelineDetailsHandler = mockPipelineDetails();
      createComponentWithApollo({ mountFn: mount, getPipelineDetailsHandler });
    });

    it('queries the correct pipeline when switching between multiple pipelines', async () => {
      await findLinkedPipeline(crossProjectPipeline.id)
        .find('[data-testid="expand-pipeline-button"]')
        .trigger('click');
      await waitForPromises();

      expect(getPipelineDetailsHandler).toHaveBeenCalledWith({
        projectPath: crossProjectPipeline.project.fullPath,
        iid: crossProjectPipeline.iid,
      });
      expect(findPipelineGraph().props('pipeline').id).toBe(crossProjectPipeline.id);

      await findLinkedPipeline(sameProjectPipeline.id)
        .find('[data-testid="expand-pipeline-button"]')
        .trigger('click');
      await waitForPromises();

      expect(getPipelineDetailsHandler).toHaveBeenCalledWith({
        projectPath: sameProjectPipeline.project.fullPath,
        iid: sameProjectPipeline.iid,
      });
      expect(findPipelineGraph().props('pipeline').id).toBe(sameProjectPipeline.id);
    });
  });
});
