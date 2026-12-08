import { GlSkeletonLoader } from '@gitlab/ui';
import MockAdapter from 'axios-mock-adapter';
import { shallowMount } from '@vue/test-utils';
import Vue from 'vue';
import VueApollo from 'vue-apollo';
import WorkItemSystemNote from '~/work_items/components/notes/system_note.vue';
import NoteHeader from '~/notes/components/note_header.vue';
import axios from '~/lib/utils/axios_utils';
import { createAlert } from '~/alert';
import descriptionVersionDetailsQuery from 'ee/work_items/graphql/notes/description_version_details.query.graphql';
import { workItemSystemNoteWithMetadata } from 'jest/work_items/mock_data';
import { HTTP_STATUS_OK, HTTP_STATUS_SERVICE_UNAVAILABLE } from '~/lib/utils/http_status';
import createMockApollo from 'helpers/mock_apollo_helper';
import waitForPromises from 'helpers/wait_for_promises';
import { createMockDirective } from 'helpers/vue_mock_directive';

jest.mock('~/behaviors/markdown/render_gfm');
jest.mock('~/alert');

Vue.use(VueApollo);

describe('EE Work item system note', () => {
  let wrapper;
  let mock;

  const diffPath = '/flightjs/Flight/-/issues/46/descriptions/167/diff';
  const deletePath = '/flightjs/Flight/-/issues/46/descriptions/167';
  const diffData = '<span class="idiff">Description</span><span class="idiff addition">Diff</span>';
  const multilinbeDiffData = `<span class="idiff">some  text

</span><span class="idiff addition">dsaf</span><span class="idiff">
more text

hello

foobar</span>`;

  const descriptionVersionDetailsResponse = {
    data: {
      note: {
        id: workItemSystemNoteWithMetadata.id,
        systemNoteMetadata: {
          id: workItemSystemNoteWithMetadata.systemNoteMetadata.id,
          descriptionVersion: {
            id: workItemSystemNoteWithMetadata.systemNoteMetadata.descriptionVersion.id,
            diffPath,
            deletePath,
            canDelete: true,
            __typename: 'DescriptionVersion',
          },
          __typename: 'SystemNoteMetadata',
        },
        __typename: 'Note',
      },
    },
  };

  const successDetailsHandler = jest.fn().mockResolvedValue(descriptionVersionDetailsResponse);

  function mockFetchDiff() {
    mock.onGet(diffPath).replyOnce(HTTP_STATUS_OK, diffData);
  }

  function mockFetchMultilineDiff() {
    mock.onGet(diffPath).replyOnce(HTTP_STATUS_OK, multilinbeDiffData);
  }

  function mockDeleteDiff(statusCode = HTTP_STATUS_OK) {
    mock.onDelete(deletePath).replyOnce(statusCode);
  }

  const findComparePreviousVersionButton = () =>
    wrapper.findComponent('[data-testid="compare-btn"]');
  const findDescriptionVersion = () => wrapper.find('[data-testid="description-version-diff"]');
  const findDescriptionVersionDeleteButton = () =>
    wrapper.findComponent('[data-testid="delete-description-version-button"]');
  const findDescriptionVersionLoadingVersion = () => wrapper.findComponent(GlSkeletonLoader);

  const createComponent = ({
    note = workItemSystemNoteWithMetadata,
    detailsHandler = successDetailsHandler,
  } = {}) => {
    mock = new MockAdapter(axios);

    wrapper = shallowMount(WorkItemSystemNote, {
      apolloProvider: createMockApollo([[descriptionVersionDetailsQuery, detailsHandler]]),
      propsData: {
        note,
      },
      directives: {
        GlTooltip: createMockDirective('gl-tooltip'),
      },
      stubs: {
        NoteHeader,
      },
      slots: {
        'extra-controls':
          '<gl-button data-testid="compare-btn">Compare with previous version</gl-button>',
      },
    });
  };

  afterEach(() => {
    mock.restore();
  });

  describe('Description version history', () => {
    describe('when the note has no description version to compare', () => {
      beforeEach(() => {
        createComponent({
          note: {
            ...workItemSystemNoteWithMetadata,
            systemNoteMetadata: {
              ...workItemSystemNoteWithMetadata.systemNoteMetadata,
              descriptionDiffAvailable: false,
            },
          },
        });
      });

      it('does not display the compare button', () => {
        expect(findComparePreviousVersionButton().exists()).toBe(false);
      });
    });

    describe('when the note has a description version to compare', () => {
      beforeEach(() => {
        createComponent();
      });

      it('should display button to toggle description diff, description version does not display', () => {
        expect(findComparePreviousVersionButton().exists()).toBe(true);
        expect(findComparePreviousVersionButton().text()).toContain(
          'Compare with previous version',
        );
        expect(findDescriptionVersion().exists()).toBe(false);
      });

      it('does not fetch description version details before the compare button is clicked', () => {
        expect(successDetailsHandler).not.toHaveBeenCalled();
      });

      it('fetches description version details for the note when the compare button is clicked', async () => {
        mockFetchDiff();

        await findComparePreviousVersionButton().vm.$emit('click');
        await waitForPromises();

        expect(successDetailsHandler).toHaveBeenCalledWith({
          noteId: workItemSystemNoteWithMetadata.id,
        });
      });

      it('click on button to toggle description diff displays description diff with delete icon button', async () => {
        mockFetchDiff();
        expect(findDescriptionVersion().exists()).toBe(false);

        await findComparePreviousVersionButton().vm.$emit('click');
        expect(findDescriptionVersionLoadingVersion().exists()).toBe(true);
        await waitForPromises();
        expect(findDescriptionVersion().exists()).toBe(true);
        expect(findDescriptionVersion().html()).toContain(diffData);
        expect(findDescriptionVersionDeleteButton().exists()).toBe(true);
      });

      it('does not refetch details or the diff when the compare button is clicked again', async () => {
        const detailsHandler = jest.fn().mockResolvedValue(descriptionVersionDetailsResponse);
        createComponent({ detailsHandler });
        mockFetchDiff();

        await findComparePreviousVersionButton().vm.$emit('click');
        await waitForPromises();

        await findComparePreviousVersionButton().vm.$emit('click');
        expect(findDescriptionVersion().exists()).toBe(false);

        await findComparePreviousVersionButton().vm.$emit('click');
        await waitForPromises();

        expect(findDescriptionVersion().html()).toContain(diffData);
        expect(detailsHandler).toHaveBeenCalledTimes(1);
        expect(mock.history.get).toHaveLength(1);
      });
    });

    describe('when fetching description version details fails', () => {
      beforeEach(async () => {
        createComponent({ detailsHandler: jest.fn().mockRejectedValue(new Error('error')) });

        await findComparePreviousVersionButton().vm.$emit('click');
        await waitForPromises();
      });

      it('shows an alert', () => {
        expect(createAlert).toHaveBeenCalledWith({
          message: 'Something went wrong while fetching description changes. Please try again.',
          captureError: true,
          error: expect.any(Error),
        });
      });

      it('does not display the description diff', () => {
        expect(findDescriptionVersion().exists()).toBe(false);
        expect(findDescriptionVersionLoadingVersion().exists()).toBe(false);
      });
    });

    describe('when the description version is no longer available', () => {
      beforeEach(async () => {
        const emptyResponse = {
          data: {
            note: {
              ...descriptionVersionDetailsResponse.data.note,
              systemNoteMetadata: {
                ...descriptionVersionDetailsResponse.data.note.systemNoteMetadata,
                descriptionVersion: null,
              },
            },
          },
        };

        createComponent({ detailsHandler: jest.fn().mockResolvedValue(emptyResponse) });

        await findComparePreviousVersionButton().vm.$emit('click');
        await waitForPromises();
      });

      it('shows an alert', () => {
        expect(createAlert).toHaveBeenCalledWith({
          message: 'Something went wrong while fetching description changes. Please try again.',
          captureError: true,
          error: new Error('Description version diffPath is missing'),
        });
      });

      it('does not request the description diff', () => {
        expect(mock.history.get).toHaveLength(0);
      });

      it('does not display the description diff', () => {
        expect(findDescriptionVersion().exists()).toBe(false);
      });
    });

    describe('Delete version history', () => {
      beforeEach(() => {
        createComponent();
        mockFetchDiff();
        findComparePreviousVersionButton().vm.$emit('click');
        return waitForPromises();
      });

      it('applies correct classes to delete button', () => {
        expect(findDescriptionVersionDeleteButton().classes()).toContain('gl-top-5');
        expect(findDescriptionVersionDeleteButton().classes()).toContain('gl-right-2');
        expect(findDescriptionVersionDeleteButton().classes()).toContain('gl-mt-2');
      });

      it('does not delete description diff if the delete request fails', async () => {
        mockDeleteDiff(HTTP_STATUS_SERVICE_UNAVAILABLE);

        findDescriptionVersionDeleteButton().vm.$emit('click');
        await waitForPromises();

        expect(findDescriptionVersionDeleteButton().exists()).toBe(true);
      });

      it('deletes description diff if the delete request succeeds', async () => {
        mockDeleteDiff();

        findDescriptionVersionDeleteButton().vm.$emit('click');
        await waitForPromises();

        expect(findDescriptionVersion().text()).toContain('Deleted');
      });
    });

    describe('Delete version history when multiline diff', () => {
      beforeEach(() => {
        createComponent();
        mockFetchMultilineDiff();
        findComparePreviousVersionButton().vm.$emit('click');
        return waitForPromises();
      });

      it('applies correct classes to delete button', () => {
        expect(findDescriptionVersionDeleteButton().classes()).toContain('gl-top-6');
        expect(findDescriptionVersionDeleteButton().classes()).toContain('gl-right-3');
      });
    });
  });
});
