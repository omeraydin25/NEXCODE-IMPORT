import { mountExtended } from 'helpers/vue_test_utils_helper';
import AutoReviewNotice from 'ee/ai/duo_agents_platform/pages/software_factory/components/auto_review_notice.vue';

const autoReviewOff = {
  available: true,
  enabled: false,
  decisionsAvailable: true,
  decisionsEnabled: true,
  decisionsLocked: false,
  locked: false,
  canUpdate: true,
};

const decisionsOff = { ...autoReviewOff, enabled: true, decisionsEnabled: false };

describe('AutoReviewNotice', () => {
  let wrapper;

  const createComponent = (props = {}) => {
    wrapper = mountExtended(AutoReviewNotice, {
      propsData: { autoReview: autoReviewOff, ...props },
    });
  };

  const findWarning = () => wrapper.findComponentByTestId('auto-review-warning');
  const findDecisionsNote = () => wrapper.findComponentByTestId('auto-review-decisions-note');
  const findAutoReviewButton = () => wrapper.findComponentByTestId('enable-auto-review-button');
  const findDecisionsButton = () => wrapper.findComponentByTestId('enable-decisions-button');

  describe('when automatic reviews are off', () => {
    describe('and the user can turn them on', () => {
      beforeEach(() => {
        createComponent();
      });

      it('warns that Review will not start, and offers to turn them on', () => {
        expect(findWarning().props()).toMatchObject({
          variant: 'warning',
          title: 'Review will not start',
        });
        expect(findWarning().text()).toContain(
          'Turning on automatic reviews applies straight away.',
        );
        expect(findAutoReviewButton().text()).toBe('Turn on automatic reviews');
        expect(findAutoReviewButton().props('loading')).toBe(false);
      });

      it('does not show the verdict warning', () => {
        expect(findDecisionsNote().exists()).toBe(false);
      });

      it('emits enable-auto-review when the button is clicked', () => {
        findAutoReviewButton().vm.$emit('click');

        expect(wrapper.emitted('enable-auto-review')).toHaveLength(1);
      });
    });

    describe('while saving', () => {
      beforeEach(() => {
        createComponent({ saving: 'auto-review' });
      });

      it('shows the button as loading', () => {
        expect(findAutoReviewButton().props('loading')).toBe(true);
      });
    });

    describe.each([
      {
        reason: 'the project cannot have Duo Code Review',
        autoReview: { ...autoReviewOff, available: false },
        text: 'GitLab Duo Code Review is not available for this project, so it cannot be turned on.',
      },
      {
        reason: 'the setting is locked',
        autoReview: { ...autoReviewOff, locked: true },
        text: 'A group or the instance has locked this setting. Ask an Owner or administrator to turn it on.',
      },
      {
        reason: 'the user cannot change project settings',
        autoReview: { ...autoReviewOff, canUpdate: false },
        text: 'Ask a project Maintainer to turn it on.',
      },
    ])('when $reason', ({ autoReview, text }) => {
      beforeEach(() => {
        createComponent({ autoReview });
      });

      it('explains why, without offering the button', () => {
        expect(findAutoReviewButton().exists()).toBe(false);
        expect(findWarning().text()).toContain(text);
      });
    });
  });

  describe('when GitLab Duo cannot approve or request changes', () => {
    describe('and the user can turn it on', () => {
      beforeEach(() => {
        createComponent({ autoReview: decisionsOff });
      });

      it('warns that reviews will have no verdict, and offers to turn it on', () => {
        expect(findDecisionsNote().props()).toMatchObject({
          variant: 'warning',
          title: 'Reviews will have no verdict',
        });
        expect(findDecisionsNote().text()).toContain(
          'Turning on approvals and change requests applies straight away.',
        );
        expect(findDecisionsButton().text()).toBe('Turn on approvals and change requests');
        expect(findDecisionsButton().props('loading')).toBe(false);
      });

      it('does not show the automatic reviews warning', () => {
        expect(findWarning().exists()).toBe(false);
      });

      it('emits enable-decisions when the button is clicked', () => {
        findDecisionsButton().vm.$emit('click');

        expect(wrapper.emitted('enable-decisions')).toHaveLength(1);
      });
    });

    describe('while saving', () => {
      beforeEach(() => {
        createComponent({ autoReview: decisionsOff, saving: 'decisions' });
      });

      it('shows the button as loading', () => {
        expect(findDecisionsButton().props('loading')).toBe(true);
      });
    });

    describe('while the other setting is saving', () => {
      beforeEach(() => {
        createComponent({ autoReview: decisionsOff, saving: 'auto-review' });
      });

      it('does not show the button as loading', () => {
        expect(findDecisionsButton().props('loading')).toBe(false);
      });
    });

    describe('when the project cannot have it', () => {
      beforeEach(() => {
        createComponent({ autoReview: { ...decisionsOff, decisionsAvailable: false } });
      });

      it('explains why, without offering the button', () => {
        expect(findDecisionsButton().exists()).toBe(false);
        expect(findDecisionsNote().text()).toContain(
          'Approval and change requests by GitLab Duo are not available for this project.',
        );
      });
    });

    describe('when a group or the instance has locked it', () => {
      beforeEach(() => {
        createComponent({ autoReview: { ...decisionsOff, decisionsLocked: true } });
      });

      it('explains the lock, without offering the button', () => {
        expect(findDecisionsButton().exists()).toBe(false);
        expect(findDecisionsNote().text()).toContain(
          'A group or the instance has locked this setting. Ask an Owner or administrator to turn it on.',
        );
      });
    });

    describe('when the user cannot change project settings', () => {
      beforeEach(() => {
        createComponent({ autoReview: { ...decisionsOff, canUpdate: false } });
      });

      it('explains who can turn it on, without offering the button', () => {
        expect(findDecisionsButton().exists()).toBe(false);
        expect(findDecisionsNote().text()).toContain('Ask a project Maintainer to turn it on.');
      });
    });
  });

  describe('when both settings are on', () => {
    beforeEach(() => {
      createComponent({ autoReview: { ...autoReviewOff, enabled: true } });
    });

    it('renders nothing', () => {
      expect(findWarning().exists()).toBe(false);
      expect(findDecisionsNote().exists()).toBe(false);
    });
  });
});
