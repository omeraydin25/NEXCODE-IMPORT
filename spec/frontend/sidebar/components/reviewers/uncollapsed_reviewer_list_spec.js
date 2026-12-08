import { shallowMount } from '@vue/test-utils';
import { nextTick } from 'vue';
import { TEST_HOST } from 'helpers/test_constants';
import DuoCodeReviewLevelDropdown from '~/sidebar/components/reviewers/duo_code_review_level_dropdown.vue';
import ReviewerAvatarLink from '~/sidebar/components/reviewers/reviewer_avatar_link.vue';
import UncollapsedReviewerList from '~/sidebar/components/reviewers/uncollapsed_reviewer_list.vue';
import { createAlert } from '~/alert';

const userDataMock = ({ approved = true, reviewState = 'UNREVIEWED' } = {}) => ({
  id: 1,
  name: 'Root',
  state: 'active',
  username: 'root',
  webUrl: `${TEST_HOST}/root`,
  avatarUrl: `${TEST_HOST}/avatar/root.png`,
  mergeRequestInteraction: {
    canMerge: true,
    canUpdate: true,
    reviewed: true,
    approved,
    reviewState,
  },
});

const DEFAULT_RENDER_COUNT = 8;

const usersMock = (count) =>
  Array.from({ length: count }, (_, index) => ({
    ...userDataMock(),
    id: index + 1,
    name: `User ${index + 1}`,
    username: `user-${index + 1}`,
  }));

jest.mock('~/alert');

describe('UncollapsedReviewerList component', () => {
  let wrapper;

  const findAllRerequestButtons = () =>
    wrapper.findAllComponents('[data-testid="re-request-button"]');
  const findLevelDropdown = () => wrapper.findComponent(DuoCodeReviewLevelDropdown);
  const findAllReviewerApprovalIcons = () => wrapper.findAll('[name="check-circle"]');
  const findAllReviewerAvatarLinks = () => wrapper.findAllComponents(ReviewerAvatarLink);
  const findMoreButton = () => wrapper.findComponent('[data-testid="user-list-more-button"]');

  const hasApprovalIconAnimation = () =>
    wrapper
      .findAll('[data-testid="reviewer-state-icon-parent"]')
      .at(0)
      .classes('merge-request-approved-icon');

  function createComponent(props = {}, provide = {}) {
    const propsData = {
      users: [],
      rootPath: TEST_HOST,
      canRerequest: true,
      ...props,
    };

    wrapper = shallowMount(UncollapsedReviewerList, {
      propsData,
      provide,
    });
  }

  describe('single reviewer', () => {
    const user = userDataMock();

    beforeEach(() => {
      createComponent({
        users: [user],
      });
    });

    it('only has one user', () => {
      expect(findAllReviewerAvatarLinks()).toHaveLength(1);
    });

    it('shows one user with avatar, and author name', () => {
      expect(wrapper.text()).toBe(user.name);
    });

    it('renders re-request loading icon', async () => {
      await findAllRerequestButtons().at(0).vm.$emit('click');

      expect(findAllRerequestButtons().at(0).props('loading')).toBe(true);
    });
  });

  describe('when reviewer status is unapproved', () => {
    beforeEach(() => {
      const user = userDataMock();

      createComponent({
        users: [
          {
            ...user,
            id: 2,
            name: 'nonrooty-nonrootersen',
            username: 'hello-world',
            mergeRequestInteraction: {
              ...user.mergeRequestInteraction,
              approved: false,
              reviewState: 'UNAPPROVED',
            },
          },
        ],
      });
    });

    it('renders re-request review button', () => {
      expect(findAllRerequestButtons().exists()).toBe(true);
    });
  });

  describe('multiple reviewers', () => {
    const user = userDataMock();
    const user2 = {
      ...user,
      id: 2,
      name: 'nonrooty-nonrootersen',
      username: 'hello-world',
      mergeRequestInteraction: {
        ...user.mergeRequestInteraction,
        approved: true,
      },
    };
    const user3 = {
      ...user,
      id: 3,
      name: 'lizabeth-wilderman',
      username: 'lizabeth-wilderman',
      mergeRequestInteraction: {
        ...user.mergeRequestInteraction,
        approved: false,
        reviewed: true,
      },
    };

    beforeEach(() => {
      createComponent({
        users: [user, user2, user3],
      });
    });

    it('has three users', () => {
      expect(findAllReviewerAvatarLinks()).toHaveLength(3);
    });

    it('shows all users with avatar, and author name', () => {
      expect(wrapper.text()).toContain(user.name);
      expect(wrapper.text()).toContain(user2.name);
      expect(wrapper.text()).toContain(user3.name);
    });

    it('renders approval icon', () => {
      expect(findAllReviewerApprovalIcons()).toHaveLength(2);
    });

    it('shows that hello-world approved', () => {
      const icon = findAllReviewerApprovalIcons().at(0);

      expect(icon.attributes('arialabel')).toBe('Reviewer approved changes');
    });

    it('renders re-request loading icon', async () => {
      await findAllRerequestButtons().at(1).vm.$emit('click');

      const allRerequestButtons = findAllRerequestButtons();

      expect(allRerequestButtons).toHaveLength(2);
      expect(allRerequestButtons.at(1).props('loading')).toBe(true);
    });
  });

  describe('when there are more reviewers than the render limit', () => {
    it('does not show the more button at the limit', () => {
      createComponent({ users: usersMock(DEFAULT_RENDER_COUNT) });

      expect(findMoreButton().exists()).toBe(false);
      expect(findAllReviewerAvatarLinks()).toHaveLength(DEFAULT_RENDER_COUNT);
    });

    describe('when over the limit', () => {
      beforeEach(() => {
        createComponent({ users: usersMock(DEFAULT_RENDER_COUNT + 2) });
      });

      it('shows only the first reviewers and a "more" label', () => {
        expect(findAllReviewerAvatarLinks()).toHaveLength(DEFAULT_RENDER_COUNT);
        expect(findMoreButton().text()).toBe('+ 2 more');
      });

      it('shows all reviewers after clicking the more button', async () => {
        await findMoreButton().vm.$emit('click');

        expect(findAllReviewerAvatarLinks()).toHaveLength(DEFAULT_RENDER_COUNT + 2);
        expect(findMoreButton().text()).toBe('- show less');
      });

      it('collapses the list again after clicking show less', async () => {
        await findMoreButton().vm.$emit('click');
        await findMoreButton().vm.$emit('click');

        expect(findAllReviewerAvatarLinks()).toHaveLength(DEFAULT_RENDER_COUNT);
        expect(findMoreButton().text()).toBe('+ 2 more');
      });
    });
  });

  describe('when updating reviewers list', () => {
    it('does not animate icon on initial page load', () => {
      const user = userDataMock({ approved: true });
      createComponent({ users: [user] });

      expect(hasApprovalIconAnimation()).toBe(false);
    });

    it('does not animate icon when adding a new reviewer', async () => {
      const user = userDataMock({ approved: true });
      const anotherUser = { ...user, id: 2 };
      createComponent({ users: [user] });

      await wrapper.setProps({ users: [user, anotherUser] });

      expect(
        findAllReviewerApprovalIcons().wrappers.every((w) =>
          w.classes('merge-request-approved-icon'),
        ),
      ).toBe(false);
    });

    it('removes animation CSS class after 1500ms', async () => {
      const previousUserState = userDataMock({ approved: false });
      const currentUserState = userDataMock({ approved: true });

      createComponent({
        users: [previousUserState],
      });

      await wrapper.setProps({
        users: [currentUserState],
      });

      expect(hasApprovalIconAnimation()).toBe(true);

      jest.advanceTimersByTime(1500);
      await nextTick();

      expect(findAllReviewerApprovalIcons().at(0).classes('merge-request-approved-icon')).toBe(
        false,
      );
    });

    describe('when reviewer was present in the list', () => {
      it.each`
        previousApprovalState | currentApprovalState | shouldAnimate
        ${false}              | ${true}              | ${true}
        ${true}               | ${true}              | ${false}
      `(
        'when approval state changes from $previousApprovalState to $currentApprovalState',
        async ({ previousApprovalState, currentApprovalState, shouldAnimate }) => {
          const previousUserState = userDataMock({ approved: previousApprovalState });
          const currentUserState = userDataMock({ approved: currentApprovalState });

          createComponent({
            users: [previousUserState],
          });

          await wrapper.setProps({
            users: [currentUserState],
          });

          expect(hasApprovalIconAnimation()).toBe(shouldAnimate);
        },
      );
    });
  });

  describe('reviewer state icons', () => {
    it.each`
      reviewState            | approved | icon               | iconClass
      ${'UNREVIEWED'}        | ${false} | ${'dash-circle'}   | ${'gl-fill-icon-default'}
      ${'REVIEWED'}          | ${true}  | ${'check-circle'}  | ${'gl-fill-icon-success'}
      ${'REVIEWED'}          | ${false} | ${'comment-lines'} | ${'gl-fill-icon-info'}
      ${'REQUESTED_CHANGES'} | ${false} | ${'error'}         | ${'gl-fill-icon-danger'}
    `(
      'renders $icon for reviewState:$reviewState and approved:$approved',
      ({ reviewState, approved, icon, iconClass }) => {
        const user = userDataMock({ approved, reviewState });

        createComponent({
          users: [user],
        });

        expect(wrapper.findComponent('[data-testid="reviewer-state-icon"]').props('name')).toBe(
          icon,
        );
        expect(wrapper.find('[data-testid="reviewer-state-icon"]').classes()).toEqual([iconClass]);
      },
    );
  });

  describe('re-requesting review', () => {
    it.each`
      description          | reviewState     | canRerequest | expectedButtonVisibility
      ${'should show'}     | ${'UNAPPROVED'} | ${true}      | ${true}
      ${'should not show'} | ${'UNAPPROVED'} | ${false}     | ${false}
      ${'should show'}     | ${'UNREVIEWED'} | ${true}      | ${true}
      ${'should not show'} | ${'UNREVIEWED'} | ${false}     | ${false}
    `(
      '$description re-request button for users with state:$reviewState when canRerequest:$canRerequest',
      ({ reviewState, canRerequest, expectedButtonVisibility }) => {
        createComponent({
          users: [userDataMock({ reviewState })],
          canRerequest,
        });
        expect(findAllRerequestButtons().exists()).toBe(expectedButtonVisibility);
      },
    );
  });

  describe('when Duo Code Review bot is actively reviewing', () => {
    it('hides the re-request button when reviewState is REVIEW_STARTED', () => {
      createComponent({
        users: [
          {
            ...userDataMock({ reviewState: 'REVIEW_STARTED', approved: false }),
            type: 'DUO_CODE_REVIEW_BOT',
          },
        ],
        canRerequest: true,
      });
      expect(findAllRerequestButtons().exists()).toBe(false);
    });

    it('shows the re-request button when reviewState is REVIEWED', () => {
      createComponent({
        users: [
          {
            ...userDataMock({ reviewState: 'REVIEWED', approved: false }),
            type: 'DUO_CODE_REVIEW_BOT',
          },
        ],
        canRerequest: true,
      });
      expect(findAllRerequestButtons().exists()).toBe(true);
    });
  });

  describe('with the Duo Code Review bot', () => {
    const createDuoBot = ({ lastLevel = null, reviewState = 'REVIEWED' } = {}) => {
      const user = userDataMock({ reviewState, approved: false });

      return {
        ...user,
        type: 'DUO_CODE_REVIEW_BOT',
        mergeRequestInteraction: {
          ...user.mergeRequestInteraction,
          duoCodeReviewLastLevel: lastLevel,
        },
      };
    };

    const createWithStandardFlow = (users) =>
      createComponent(
        { users, duoCodeReviewDefaultLevel: 'LITE' },
        { glFeatures: { duoCodeReviewStandardFlow: true } },
      );

    it('re-requests a review without a level when the standard flow is disabled', () => {
      const duoBot = createDuoBot({ lastLevel: 'STANDARD' });
      createComponent({ users: [duoBot] });

      const button = findAllRerequestButtons().at(0);
      button.vm.$emit('click');

      expect(findLevelDropdown().exists()).toBe(false);
      expect(button.attributes('aria-label')).toBe('Re-request review');
      expect(wrapper.emitted('request-review')[0][0]).toMatchObject({
        userId: duoBot.id,
        level: null,
      });
    });

    // The level choice is EE-only, so FOSS never shows it.
    (IS_EE ? describe : describe.skip)('when the standard flow is enabled', () => {
      it('shows the level dropdown next to the re-request button', () => {
        createWithStandardFlow([createDuoBot({ lastLevel: 'STANDARD' })]);

        expect(findLevelDropdown().props()).toMatchObject({
          lastLevel: 'STANDARD',
          defaultLevel: 'LITE',
        });
        expect(findAllRerequestButtons()).toHaveLength(1);
      });

      it('requests a review at the selected level', async () => {
        const duoBot = createDuoBot({ lastLevel: 'STANDARD' });
        createWithStandardFlow([duoBot]);

        findLevelDropdown().vm.$emit('select', 'LITE');
        await nextTick();

        expect(wrapper.emitted('request-review')[0][0]).toMatchObject({
          userId: duoBot.id,
          level: 'LITE',
        });
        expect(findLevelDropdown().props('disabled')).toBe(true);
      });

      it.each`
        lastLevel     | title
        ${'STANDARD'} | ${'Re-request Standard review'}
        ${null}       | ${'Re-request review'}
      `(
        're-requests a review at the last level when the last level is $lastLevel',
        ({ lastLevel, title }) => {
          const duoBot = createDuoBot({ lastLevel });
          createWithStandardFlow([duoBot]);

          const button = findAllRerequestButtons().at(0);
          button.vm.$emit('click');

          expect(button.attributes('aria-label')).toBe(title);
          expect(wrapper.emitted('request-review')[0][0]).toMatchObject({
            userId: duoBot.id,
            level: lastLevel,
          });
        },
      );

      it('hides the level dropdown until the default level loads', () => {
        createComponent(
          { users: [createDuoBot()] },
          { glFeatures: { duoCodeReviewStandardFlow: true } },
        );

        expect(findLevelDropdown().exists()).toBe(false);
      });

      it('hides the level dropdown while a review is in progress', () => {
        createWithStandardFlow([createDuoBot({ reviewState: 'REVIEW_STARTED' })]);

        expect(findLevelDropdown().exists()).toBe(false);
      });

      it('keeps the re-request button without a level choice for other reviewers', () => {
        createWithStandardFlow([userDataMock({ reviewState: 'REVIEWED', approved: false })]);

        expect(findLevelDropdown().exists()).toBe(false);
        expect(findAllRerequestButtons().at(0).attributes('aria-label')).toBe('Re-request review');
      });
    });
  });

  describe('when a human reviewer has started a review', () => {
    it('still shows the re-request button', () => {
      createComponent({
        users: [userDataMock({ reviewState: 'REVIEW_STARTED', approved: false })],
        canRerequest: true,
      });
      expect(findAllRerequestButtons().exists()).toBe(true);
    });
  });

  describe('handling review request with error messages', () => {
    const user = userDataMock();

    beforeAll(() => {
      createAlert.mockImplementation(jest.fn());
    });

    afterAll(() => {
      createAlert.mockRestore();
    });

    beforeEach(() => {
      createAlert.mockClear();

      createComponent({
        users: [user],
      });
    });

    it('shows an alert when requestReviewComplete receives an error message', async () => {
      await findAllRerequestButtons().at(0).vm.$emit('click');

      const errorMessage = "You don't have access to GitLab Duo Code Review.";
      wrapper.vm.requestReviewComplete(user.id, false, errorMessage);

      expect(createAlert).toHaveBeenCalledWith({
        message: errorMessage,
      });

      expect(wrapper.vm.loadingStates[user.id]).toBeNull();
    });

    it('does not show an alert when requestReviewComplete fails without an error message', async () => {
      await findAllRerequestButtons().at(0).vm.$emit('click');

      wrapper.vm.requestReviewComplete(user.id, false);

      expect(createAlert).not.toHaveBeenCalled();

      expect(wrapper.vm.loadingStates[user.id]).toBeNull();
    });
  });
});
