import { GlLink, GlButton } from '@gitlab/ui';
import { nextTick } from 'vue';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';

import RequirementItem from 'ee/requirements/components/requirement_item.vue';
import RequirementStatusBadge from 'ee/requirements/components/requirement_status_badge.vue';

import { localeDateFormat } from '~/lib/utils/datetime/locale_dateformat';
import {
  requirement1,
  requirementArchived,
  mockUserPermissions,
  mockTestReport,
  requirement1 as mockRequirement,
} from '../mock_data';

const createComponent = (requirement = requirement1, propsData = {}) =>
  shallowMountExtended(RequirementItem, {
    propsData: {
      requirement,
      ...propsData,
    },
  });

describe('RequirementItem', () => {
  let wrapper;
  let wrapperArchived;

  const findLegacyReference = () => wrapper.findByText(`REQ-${mockRequirement.iid}`);

  beforeEach(() => {
    wrapper = createComponent();
    wrapperArchived = createComponent(requirementArchived);
  });

  describe('methods', () => {
    describe('handleArchiveClick', () => {
      it('emits `archive-click` event on component with object containing `requirement.iid` & `state` as "ARCHIVED" as param', async () => {
        wrapper.vm.handleArchiveClick();

        await nextTick();
        expect(wrapper.emitted()).toHaveProperty('archive-click');
        expect(wrapper.emitted('archive-click')[0]).toEqual([
          {
            iid: requirement1.iid,
            state: 'ARCHIVED',
          },
        ]);
      });
    });

    describe('handleReopenClick', () => {
      it('emits `reopen-click` event on component with object containing `requirement.iid` & `state` as "OPENED" as param', async () => {
        wrapperArchived.find('.requirement-reopen').findComponent(GlButton).vm.$emit('click');

        await nextTick();
        expect(wrapperArchived.emitted()).toHaveProperty('reopen-click');
        expect(wrapperArchived.emitted('reopen-click')[0]).toEqual([
          {
            iid: requirementArchived.iid,
            state: 'OPENED',
          },
        ]);
      });
    });
  });

  describe('template', () => {
    it('renders component container element containing class `requirement`', () => {
      expect(wrapper.classes()).toContain('requirement');
    });

    it('renders component container element with class `disabled-content` when `stateChangeRequestActive` prop is true', async () => {
      wrapper = createComponent(requirement1, { stateChangeRequestActive: true });

      await nextTick();
      expect(wrapper.classes()).toContain('disabled-content');
    });

    it('emits `show-click` event with requirement as param', () => {
      wrapper.trigger('click');

      expect(wrapper.emitted()).toHaveProperty('show-click');
      expect(wrapper.emitted('show-click')[0]).toEqual([requirement1]);
    });

    it('renders element containing requirement reference', () => {
      expect(wrapper.findByText(`#${requirement1.workItemIid}`).exists()).toBe(true);
    });

    it('renders element containing requirement legacy reference', () => {
      expect(findLegacyReference().exists()).toBe(true);
    });

    it('sets legacy reference popover target to string containing `requirement.iid` prefixed with `legacy-reference-`', () => {
      const legacyReferencePopoverId = `legacy-reference-${mockRequirement.iid}`;

      expect(findLegacyReference().attributes('id')).toBe(legacyReferencePopoverId);
      expect(wrapper.findByTestId('legacy-reference-popover').attributes('target')).toBe(
        legacyReferencePopoverId,
      );
    });

    it('renders element containing requirement title', () => {
      expect(wrapper.find('.issue-title-text').text()).toBe(requirement1.title);
    });

    it('renders element containing requirement created at', () => {
      const createdAtEl = wrapper.find('.issuable-info .issuable-authored > span');

      expect(createdAtEl.text()).toContain('created');
      expect(createdAtEl.text()).toContain('ago');
      expect(createdAtEl.attributes('title')).toBe(
        localeDateFormat.asDateTimeFullWithWeekday.format(requirement1.createdAt),
      );
    });

    it('renders element containing requirement author information', () => {
      const authorEl = wrapper.findComponent(GlLink);

      expect(authorEl.attributes('href')).toBe('/root');
      expect(authorEl.find('.author').text()).toBe(requirement1.author.name);
    });

    it('renders element containing requirement updated at', () => {
      const updatedAtEl = wrapper.find('.issuable-info .issuable-updated-at');

      expect(updatedAtEl.text()).toContain('updated');
      expect(updatedAtEl.text()).toContain('ago');
      expect(updatedAtEl.attributes('title')).toBe(
        localeDateFormat.asDateTimeFullWithWeekday.format(requirement1.updatedAt),
      );
    });

    it('renders requirement-status-badge component', () => {
      const statusBadgeElSm = wrapper.findComponent(RequirementStatusBadge);
      const statusBadgeElMd = wrapper.findComponent(RequirementStatusBadge);

      expect(statusBadgeElSm.exists()).toBe(true);
      expect(statusBadgeElMd.exists()).toBe(true);
      expect(statusBadgeElSm.props('testReport')).toBe(mockTestReport);
      expect(statusBadgeElMd.props('testReport')).toBe(mockTestReport);
    });

    it('renders element containing requirement `Edit` button when `requirement.userPermissions.updateRequirement` is true', () => {
      const editButtonEl = wrapper.find('.requirement-edit').findComponent(GlButton);

      expect(editButtonEl.exists()).toBe(true);
      expect(editButtonEl.attributes('title')).toBe('Edit');

      editButtonEl.vm.$emit('click');

      expect(wrapper.emitted()).toHaveProperty('edit-click');
      expect(wrapper.emitted('edit-click')[0]).toEqual([wrapper.vm.requirement]);
    });

    it('does not render element containing requirement `Edit` button when `requirement.userPermissions.updateRequirement` is false', () => {
      const wrapperNoEdit = createComponent({
        ...requirement1,
        userPermissions: {
          ...mockUserPermissions,
          updateRequirement: false,
        },
      });

      expect(wrapperNoEdit.find('.requirement-edit').exists()).toBe(false);

      wrapperNoEdit.destroy();
    });

    it('renders element containing requirement `Archive` button when `requirement.userPermissions.updateRequirement` is true', () => {
      const archiveButtonEl = wrapper.find('.requirement-archive').findComponent(GlButton);

      expect(archiveButtonEl.exists()).toBe(true);
      expect(archiveButtonEl.attributes('title')).toBe('Archive');
    });

    it('does not render element containing requirement `Archive` button when `requirement.userPermissions.updateRequirement` is false', () => {
      const wrapperNoArchive = createComponent({
        ...requirement1,
        userPermissions: {
          ...mockUserPermissions,
          updateRequirement: false,
        },
      });

      expect(wrapperNoArchive.find('.requirement-archive').exists()).toBe(false);

      wrapperNoArchive.destroy();
    });

    it('renders `Reopen` button when current requirement is archived and `requirement.userPermissions.updateRequirement` is true', () => {
      const reopenButton = wrapperArchived.find('.requirement-reopen').findComponent(GlButton);

      expect(reopenButton.exists()).toBe(true);
      expect(reopenButton.props('loading')).toBe(false);
      expect(reopenButton.text()).toBe('Reopen');
    });

    it('does not render `Reopen` button when current requirement is archived and `requirement.userPermissions.updateRequirement` is false', async () => {
      wrapperArchived.setProps({
        requirement: {
          ...requirementArchived,
          userPermissions: {
            ...mockUserPermissions,
            updateRequirement: false,
          },
        },
      });

      await nextTick();
      expect(wrapperArchived.find('.requirement-reopen').exists()).toBe(false);
    });
  });
});
