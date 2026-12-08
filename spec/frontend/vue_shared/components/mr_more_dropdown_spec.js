import { nextTick } from 'vue';
import MockAdapter from 'axios-mock-adapter';
import { mountExtended } from 'helpers/vue_test_utils_helper';
import { createMockDirective, getBinding } from 'helpers/vue_mock_directive';
import { useMockLocationHelper } from 'helpers/mock_window_location_helper';
import waitForPromises from 'helpers/wait_for_promises';
import { TEST_HOST } from 'spec/test_constants';
import { createAlert } from '~/alert';
import axios from '~/lib/utils/axios_utils';
import { HTTP_STATUS_INTERNAL_SERVER_ERROR, HTTP_STATUS_OK } from '~/lib/utils/http_status';
import { setCookie } from '~/lib/utils/common_utils';
import MRMoreActionsDropdown from '~/vue_shared/components/mr_more_dropdown.vue';
import AbuseCategorySelector from '~/abuse_reports/components/abuse_category_selector.vue';

jest.mock('~/alert');
jest.mock('~/vue_shared/plugins/global_toast');
jest.mock('~/lib/utils/common_utils', () => ({
  ...jest.requireActual('~/lib/utils/common_utils'),
  setCookie: jest.fn(),
}));

describe('MR More actions sidebar', () => {
  let wrapper;
  let axiosMock;

  beforeEach(() => {
    axiosMock = new MockAdapter(axios);
  });

  afterEach(() => {
    axiosMock.restore();
  });

  const findMoreDropdown = () => wrapper.findByTestId('dropdown-toggle');
  const findMoreDropdownTooltip = () => getBinding(findMoreDropdown().element, 'gl-tooltip');
  const findMarkAsReadyAndDraftOption = () => wrapper.findByTestId('ready-and-draft-action');
  const findCopyReferenceButton = () => wrapper.findByTestId('copy-reference');
  const findReopenMergeRequestOption = () => wrapper.findByTestId('reopen-merge-request');
  const findReportAbuseOption = () => wrapper.findByTestId('report-abuse-option');
  const findLockMergeRequestOption = () => wrapper.findByTestId('lock-merge-request');
  const findAiOverviewToggle = () => wrapper.findByTestId('toggle-ai-overview');
  const findAbuseCategorySelector = () => wrapper.findComponent(AbuseCategorySelector);

  const createComponent = ({
    isCurrentUser = true,
    open = false,
    canUpdateMergeRequest = false,
    aiOverviewAvailable = false,
    aiOverviewEnabled = false,
    showLock = true,
    draft = false,
  } = {}) => {
    wrapper = mountExtended(MRMoreActionsDropdown, {
      directives: {
        GlTooltip: createMockDirective('gl-tooltip'),
      },
      propsData: {
        mr: {
          iid: 1,
          draft,
        },
        url: `${TEST_HOST}/mr`,
        isCurrentUser,
        open,
        canUpdateMergeRequest,
        aiOverviewAvailable,
        aiOverviewEnabled,
        showLock,
      },
    });
  };

  describe('Draft/Reopen MR', () => {
    it('should not have the ready and draft option when the MR is open and `canUpdateMergeRequest` is false', () => {
      createComponent({
        open: true,
        canUpdateMergeRequest: false,
      });

      expect(findMarkAsReadyAndDraftOption().exists()).toBe(false);
    });

    it('should have the ready and draft option when the MR is open and `canUpdateMergeRequest` is true', () => {
      createComponent({
        open: true,
        canUpdateMergeRequest: true,
      });

      expect(findMarkAsReadyAndDraftOption().exists()).toBe(true);
    });

    it('should have the reopen option when the MR is closed and `canUpdateMergeRequest` is true', () => {
      createComponent({
        open: false,
        canUpdateMergeRequest: true,
      });

      expect(findReopenMergeRequestOption().exists()).toBe(true);
    });

    it('should not have the reopen option when the MR is closed and `canUpdateMergeRequest` is false', () => {
      createComponent({
        open: false,
        canUpdateMergeRequest: false,
      });

      expect(findReopenMergeRequestOption().exists()).toBe(false);
    });
  });

  describe('ready and draft option', () => {
    const findDraftOptionButton = () => findMarkAsReadyAndDraftOption().find('button');

    beforeEach(() => {
      createComponent({ open: true, canUpdateMergeRequest: true, draft: true });
    });

    it('offers to mark the merge request as ready', () => {
      expect(findMarkAsReadyAndDraftOption().text()).toBe('Mark as ready');
    });

    describe('when the draft status changes elsewhere on the page', () => {
      beforeEach(async () => {
        document.dispatchEvent(
          new CustomEvent('merge_request:title_updated', {
            detail: { title: 'Title', titleHtml: 'Title', isDraft: false },
          }),
        );
        await nextTick();
      });

      it('offers to mark the merge request as draft', () => {
        expect(findMarkAsReadyAndDraftOption().text()).toBe('Mark as draft');
      });
    });

    describe('when marking as ready succeeds', () => {
      beforeEach(async () => {
        axiosMock
          .onPut(`${TEST_HOST}/mr?merge_request[wip_event]=ready`)
          .reply(HTTP_STATUS_OK, { title: 'Title', title_html: 'Title' });
        findDraftOptionButton().trigger('click');
        await waitForPromises();
      });

      it('offers to mark the merge request as draft', () => {
        expect(findMarkAsReadyAndDraftOption().text()).toBe('Mark as draft');
      });
    });

    describe('when the draft status changes while marking as ready', () => {
      beforeEach(async () => {
        axiosMock
          .onPut(`${TEST_HOST}/mr?merge_request[wip_event]=ready`)
          .reply(HTTP_STATUS_OK, { title: 'Title', title_html: 'Title' });
        findDraftOptionButton().trigger('click');
        document.dispatchEvent(
          new CustomEvent('merge_request:title_updated', {
            detail: { title: 'Title', titleHtml: 'Title', isDraft: false },
          }),
        );
        await waitForPromises();
      });

      it('offers to mark the merge request as draft', () => {
        expect(findMarkAsReadyAndDraftOption().text()).toBe('Mark as draft');
      });
    });

    describe('when marking as ready fails', () => {
      beforeEach(async () => {
        axiosMock.onPut().reply(HTTP_STATUS_INTERNAL_SERVER_ERROR);
        findDraftOptionButton().trigger('click');
        await waitForPromises();
      });

      it('still offers to mark the merge request as ready', () => {
        expect(findMarkAsReadyAndDraftOption().text()).toBe('Mark as ready');
      });

      it('shows an error', () => {
        expect(createAlert).toHaveBeenCalledWith({
          message: 'Something went wrong. Please try again.',
        });
      });
    });
  });

  describe('Lock merge request', () => {
    it.each`
      copy            | canUpdateMergeRequest | expected
      ${'should'}     | ${true}               | ${true}
      ${'should not'} | ${false}              | ${false}
    `(
      '$copy have the lock option when `canUpdateMergeRequest` is $canUpdateMergeRequest',
      ({ canUpdateMergeRequest, expected }) => {
        createComponent({
          canUpdateMergeRequest,
        });
        expect(findLockMergeRequestOption().exists()).toBe(expected);
      },
    );

    it('does not have the lock option when `showLock` is false', () => {
      createComponent({ canUpdateMergeRequest: true, showLock: false });

      expect(findLockMergeRequestOption().exists()).toBe(false);
    });
  });

  describe('Copy reference', () => {
    it('should be visible', () => {
      createComponent();

      expect(findCopyReferenceButton().exists()).toBe(true);
    });
  });

  describe('Report abuse action', () => {
    it('should not have the option by default', () => {
      createComponent();

      expect(findReportAbuseOption().exists()).toBe(false);
    });

    it('should have the option when not the current user', () => {
      createComponent({ isCurrentUser: false });

      expect(findReportAbuseOption().exists()).toBe(true);
    });

    it('reports from the current page URL rather than the server-rendered url prop', async () => {
      createComponent({ isCurrentUser: false });

      wrapper.findComponentByTestId('report-abuse-option').vm.$emit('action');
      await nextTick();

      expect(findAbuseCategorySelector().props('reportedFromUrl')).toBe(window.location.href);
    });
  });

  describe('AI overview toggle', () => {
    useMockLocationHelper();

    it('is hidden when the AI overview is not available', () => {
      createComponent();

      expect(findAiOverviewToggle().exists()).toBe(false);
    });

    it('offers to opt in when the AI overview is available but not enabled', () => {
      createComponent({ aiOverviewAvailable: true });

      expect(findAiOverviewToggle().text()).toBe('Try the new overview');
    });

    it('offers to opt out when the AI overview is enabled', () => {
      createComponent({ aiOverviewAvailable: true, aiOverviewEnabled: true });

      expect(findAiOverviewToggle().text()).toBe('Switch to the classic overview');
    });

    it.each`
      aiOverviewEnabled | cookieValue
      ${false}          | ${'true'}
      ${true}           | ${'false'}
    `(
      'writes $cookieValue and reloads when enabled is $aiOverviewEnabled',
      ({ aiOverviewEnabled, cookieValue }) => {
        createComponent({ aiOverviewAvailable: true, aiOverviewEnabled });

        findAiOverviewToggle().find('button').trigger('click');

        expect(setCookie).toHaveBeenCalledWith('mr_ai_overview_enabled', cookieValue);
        expect(window.location.reload).toHaveBeenCalled();
      },
    );
  });

  describe('More actions menu', () => {
    createComponent();

    it('renders the dropdown button', () => {
      createComponent();

      expect(findMoreDropdown().exists()).toBe(true);
    });

    it('renders tooltip', () => {
      createComponent();

      expect(findMoreDropdownTooltip().value).toBe('More actions');
      expect(findMoreDropdownTooltip().modifiers.bottom).toBe(true);
    });
  });
});
