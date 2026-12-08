import { GlButton, GlModal } from '@gitlab/ui';
import Vue from 'vue';
import VueApollo from 'vue-apollo';
import { createControlledMockApollo } from 'helpers/mock_apollo_helper';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import toast from '~/vue_shared/plugins/global_toast';
import { config } from '~/graphql_shared/issuable_client';
import WorkItemSendToSoftwareFactory from 'ee/work_items/components/work_item_send_to_software_factory.vue';
import workItemSoftwareFactoryQuery from 'ee/work_items/graphql/work_item_software_factory.query.graphql';
import workItemSendToSoftwareFactoryMutation from 'ee/work_items/graphql/work_item_send_to_software_factory.mutation.graphql';
import {
  buildSendToSoftwareFactoryResponse,
  buildSoftwareFactoryResponse,
} from 'ee_else_ce_jest/work_items/mock_data';

jest.mock('~/sentry/sentry_browser_wrapper');
jest.mock('~/vue_shared/plugins/global_toast');

Vue.use(VueApollo);

describe('WorkItemSendToSoftwareFactory', () => {
  let wrapper;
  let apollo;
  let queryHandler;
  let mutationHandler;

  const workItemId = 'gid://gitlab/WorkItem/1';

  const canSendResponse = buildSoftwareFactoryResponse({
    softwareFactory: { canSend: true, inFactory: false },
  });
  const inFactoryResponse = buildSoftwareFactoryResponse({
    softwareFactory: { canSend: false, inFactory: true },
  });

  const createComponent = ({ queryResponse = canSendResponse } = {}) => {
    queryHandler = jest.fn().mockReturnValue(queryResponse);
    mutationHandler = jest.fn().mockReturnValue(buildSendToSoftwareFactoryResponse());
    // The real type policies merge `features` widget by widget, as on the page.
    apollo = createControlledMockApollo(
      [
        [workItemSoftwareFactoryQuery, queryHandler],
        [workItemSendToSoftwareFactoryMutation, mutationHandler],
      ],
      {},
      config.cacheConfig,
    );

    wrapper = shallowMountExtended(WorkItemSendToSoftwareFactory, {
      apolloProvider: apollo.apolloProvider,
      propsData: { workItemId },
    });
  };

  const findButton = () => wrapper.findComponent(GlButton);
  const findModal = () => wrapper.findComponent(GlModal);

  const openAndConfirm = async () => {
    findButton().vm.$emit('click');
    await findModal().vm.$emit('primary');
  };

  describe('while the Software Factory state loads', () => {
    beforeEach(() => {
      createComponent();
    });

    it('renders nothing', () => {
      expect(findButton().exists()).toBe(false);
    });

    it('requests the state of the work item', () => {
      expect(queryHandler).toHaveBeenCalledWith({ id: workItemId });
    });
  });

  describe.each`
    description                                   | queryResponse
    ${'the Software Factory is not available'}    | ${buildSoftwareFactoryResponse()}
    ${'the work item cannot be sent'}             | ${buildSoftwareFactoryResponse({ softwareFactory: { canSend: false, inFactory: false } })}
    ${'the work item is in the Software Factory'} | ${inFactoryResponse}
  `('when $description', ({ queryResponse }) => {
    beforeEach(async () => {
      createComponent({ queryResponse });
      await apollo.resolveQuery(workItemSoftwareFactoryQuery);
    });

    it('renders nothing', () => {
      expect(findButton().exists()).toBe(false);
    });
  });

  describe('when the state cannot be loaded', () => {
    const error = new Error('Gitaly is unavailable');

    beforeEach(async () => {
      createComponent();
      await apollo.rejectQuery(workItemSoftwareFactoryQuery, error);
    });

    it('renders nothing', () => {
      expect(findButton().exists()).toBe(false);
    });

    it('reports the error to Sentry', () => {
      expect(Sentry.captureException).toHaveBeenCalledWith(expect.any(Error));
    });
  });

  describe('when the work item can be sent', () => {
    beforeEach(async () => {
      createComponent();
      await apollo.resolveQuery(workItemSoftwareFactoryQuery);
    });

    it('renders the button', () => {
      expect(findButton().text()).toBe('Send to Software Factory');
    });

    it('keeps the confirmation dialog closed', () => {
      expect(findModal().props('visible')).toBe(false);
    });

    describe('when a later state check fails', () => {
      beforeEach(async () => {
        apollo.client.refetchQueries({ include: [workItemSoftwareFactoryQuery] }).catch(() => {});
        await apollo.rejectQuery(workItemSoftwareFactoryQuery, new Error('Gitaly error'));
      });

      it('hides the button', () => {
        expect(findButton().exists()).toBe(false);
      });
    });

    describe('when the button is clicked', () => {
      beforeEach(() => {
        findButton().vm.$emit('click');
      });

      it('opens the confirmation dialog', () => {
        expect(findModal().props()).toMatchObject({
          visible: true,
          title: 'Send to Software Factory?',
          actionPrimary: { text: 'Send to Software Factory', attributes: { variant: 'confirm' } },
          actionCancel: { text: 'Cancel' },
        });
      });

      it('explains what a send does', () => {
        const text = findModal().text();

        expect(text).toContain('Before you send this work item, note:');
        expect(text).toContain(
          'You cannot undo this. The work item stays in the Software Factory.',
        );
        expect(text).toContain(
          'You cannot stop the Software Factory. To stop work, cancel each session.',
        );
        expect(text).toContain(
          'If the workplan of this work item is ready, GitLab Duo Developer starts work at once.',
        );
      });

      it('does not send the work item', () => {
        expect(mutationHandler).not.toHaveBeenCalled();
      });
    });

    describe('when the send is confirmed', () => {
      beforeEach(async () => {
        await openAndConfirm();
      });

      it('sends the work item', () => {
        expect(mutationHandler).toHaveBeenCalledWith({ input: { id: workItemId } });
      });

      it('shows the button as loading', () => {
        expect(findButton().props('loading')).toBe(true);
      });

      describe('when the send succeeds', () => {
        beforeEach(async () => {
          queryHandler.mockReturnValue(inFactoryResponse);
          await apollo.resolveMutation(workItemSendToSoftwareFactoryMutation);
        });

        it('requests the state of the work item again', () => {
          expect(queryHandler).toHaveBeenCalledTimes(2);
        });

        it('confirms the send in a toast', () => {
          expect(toast).toHaveBeenCalledWith('Work item sent to the Software Factory.');
        });

        it('hides the button before the state arrives', () => {
          expect(findButton().exists()).toBe(false);
        });

        it('keeps the earlier `canSend` next to the `inFactory` of the send', () => {
          expect(
            apollo.client.readQuery({
              query: workItemSoftwareFactoryQuery,
              variables: { id: workItemId },
            }).workItem.features.agentPlan.softwareFactory,
          ).toEqual({ __typename: 'WorkItemSoftwareFactory', canSend: true, inFactory: true });
        });

        describe('when the new state arrives', () => {
          const cachedFeatures = () =>
            apollo.client.cache.extract()[`WorkItem:${workItemId}`].features;

          beforeEach(async () => {
            await apollo.resolveQuery(workItemSoftwareFactoryQuery);
          });

          it('hides the button', () => {
            expect(findButton().exists()).toBe(false);
          });

          it('keeps the features that the send wrote', () => {
            expect(cachedFeatures().agentPlan.aiPlanningEnabled).toBe(true);
            expect(cachedFeatures().status.status).toEqual({
              __ref: 'WorkItemStatus:gid://gitlab/WorkItems::Statuses::SystemDefined::Status/2',
            });
          });

          it('emits no error', () => {
            expect(wrapper.emitted('error')).toBeUndefined();
          });
        });

        describe('when the new state cannot be loaded', () => {
          beforeEach(async () => {
            await apollo.rejectQuery(workItemSoftwareFactoryQuery, new Error('Gitaly error'));
          });

          it('hides the button', () => {
            expect(findButton().exists()).toBe(false);
          });

          it('reports the error to Sentry once', () => {
            expect(Sentry.captureException).toHaveBeenCalledTimes(1);
          });

          it('emits no error', () => {
            expect(wrapper.emitted('error')).toBeUndefined();
          });
        });
      });

      describe('when the send is refused', () => {
        beforeEach(async () => {
          await apollo.resolveMutation(
            workItemSendToSoftwareFactoryMutation,
            buildSendToSoftwareFactoryResponse({
              errors: ['No active automation starts on the triage status Start.', 'Second reason.'],
            }),
          );
        });

        it('emits the reasons', () => {
          expect(wrapper.emitted('error')).toEqual([
            ['No active automation starts on the triage status Start.\nSecond reason.'],
          ]);
        });

        it('does not request the state again', () => {
          expect(queryHandler).toHaveBeenCalledTimes(1);
        });

        it('shows no toast', () => {
          expect(toast).not.toHaveBeenCalled();
        });

        it('keeps the button', () => {
          expect(findButton().exists()).toBe(true);
        });

        it('keeps the button available', () => {
          expect(findButton().props('loading')).toBe(false);
        });
      });

      describe('when the request fails', () => {
        const error = new Error('Too many requests');

        beforeEach(async () => {
          await apollo.rejectMutation(workItemSendToSoftwareFactoryMutation, error);
        });

        it('shows no toast', () => {
          expect(toast).not.toHaveBeenCalled();
        });

        it('emits a generic error', () => {
          expect(wrapper.emitted('error')).toEqual([
            ['Could not send the work item to the Software Factory. Try again.'],
          ]);
        });

        it('reports the error to Sentry', () => {
          expect(Sentry.captureException).toHaveBeenCalledWith(expect.any(Error));
        });

        it('keeps the button available', () => {
          expect(findButton().props('loading')).toBe(false);
        });
      });
    });
  });
});
