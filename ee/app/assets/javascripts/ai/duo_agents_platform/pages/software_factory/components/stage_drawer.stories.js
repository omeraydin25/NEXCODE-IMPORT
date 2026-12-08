import StageDrawer from './stage_drawer.vue';

const flows = [
  { id: 414, name: 'Developer flow', foundationalFlowReference: 'developer/v1' },
  { id: 415, name: 'Workplan flow', foundationalFlowReference: 'workplan/v1' },
  { id: 416, name: 'Custom flow', foundationalFlowReference: null },
];

const buildStage = {
  name: 'build',
  skipped: false,
  status: 'In dev',
  start: 'automated',
  exit: 'automated',
  flow: 414,
  markMergeRequestsReady: true,
};

const reviewStage = { ...buildStage, name: 'review', status: 'In review', exit: 'manual' };

const message = (path, text) => ({ path, code: 'example', message: text });

export default {
  component: StageDrawer,
  title: 'ee/ai/duo_agents_platform/pages/software_factory/components/stage_drawer',
  argTypes: {
    close: { action: 'close' },
    updateStage: { action: 'update-stage' },
    toggleEnabled: { action: 'toggle-enabled' },
    createStatus: { action: 'create-status' },
  },
};

const Template = (args, { argTypes }) => ({
  components: { StageDrawer },
  props: Object.keys(argTypes),
  template: `
    <stage-drawer
      v-bind="$props"
      @close="close"
      @update-stage="updateStage"
      @toggle-enabled="toggleEnabled"
      @create-status="createStatus"
    />`,
});

export const Default = Template.bind({});
Default.args = {
  open: true,
  stage: buildStage,
  nextStage: { name: 'review', skipped: false, status: 'In review' },
  statusNames: ['Start', 'In dev', 'In review', 'Done'],
  usedStatuses: { start: 'Triage' },
  canCreateStatus: true,
  flows,
  errors: [],
  warnings: [],
};

export const ManualStart = Template.bind({});
ManualStart.args = {
  ...Default.args,
  stage: { ...buildStage, start: 'manual', exit: 'manual', flow: null },
};

export const NotEnabled = Template.bind({});
NotEnabled.args = { ...Default.args, stage: { name: 'verify', skipped: true } };

// The drawer renders whatever the validator puts in `warnings`. A not-enabled flow is an error
// today, not a warning: see https://gitlab.com/gitlab-org/gitlab/-/work_items/639433.
export const WithWarnings = Template.bind({});
WithWarnings.args = {
  ...Default.args,
  warnings: [
    message('stages.build.flow', '414 is not a flow enabled in this project.'),
    message('stages.build.exit', 'Flow chaining is off for this group.'),
    message('stages.build.nope', 'stages.build.nope is not a known setting and is ignored.'),
  ],
};

export const WithErrors = Template.bind({});
WithErrors.args = {
  ...Default.args,
  errors: [
    message('stages.build.flow', 'A flow is required when the start is automated.'),
    message('status.build', '"In dev" is not a work item status in this project.'),
  ],
};

export const ReviewStage = Template.bind({});
ReviewStage.args = {
  ...Default.args,
  stage: reviewStage,
  nextStage: { name: 'ship', skipped: false, status: 'Done' },
};
