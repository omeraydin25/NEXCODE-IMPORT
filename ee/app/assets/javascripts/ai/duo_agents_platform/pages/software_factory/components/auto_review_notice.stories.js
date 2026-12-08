import AutoReviewNotice from './auto_review_notice.vue';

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

export default {
  component: AutoReviewNotice,
  title: 'ee/ai/duo_agents_platform/pages/software_factory/components/auto_review_notice',
  argTypes: {
    enableAutoReview: { action: 'enable-auto-review' },
    enableDecisions: { action: 'enable-decisions' },
  },
};

const Template = (args, { argTypes }) => ({
  components: { AutoReviewNotice },
  props: Object.keys(argTypes),
  template: `
    <auto-review-notice
      v-bind="$props"
      @enable-auto-review="enableAutoReview"
      @enable-decisions="enableDecisions"
    />`,
});

export const Warning = Template.bind({});
Warning.args = { autoReview: autoReviewOff };

export const Saving = Template.bind({});
Saving.args = { ...Warning.args, saving: 'auto-review' };

export const Locked = Template.bind({});
Locked.args = { autoReview: { ...autoReviewOff, locked: true } };

export const NoVerdicts = Template.bind({});
NoVerdicts.args = { autoReview: decisionsOff };

export const NoVerdictsSaving = Template.bind({});
NoVerdictsSaving.args = { autoReview: decisionsOff, saving: 'decisions' };

export const NoVerdictsLocked = Template.bind({});
NoVerdictsLocked.args = { autoReview: { ...decisionsOff, decisionsLocked: true } };

export const NoVerdictsUnavailable = Template.bind({});
NoVerdictsUnavailable.args = { autoReview: { ...decisionsOff, decisionsAvailable: false } };
