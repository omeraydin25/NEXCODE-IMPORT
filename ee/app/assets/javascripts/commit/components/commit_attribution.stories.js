import defaultAvatarUrl from 'images/no_avatar.png';
import CommitAttribution from './commit_attribution.vue';

export default {
  component: CommitAttribution,
  title: 'ee/commit/components/commit_attribution',
};

const author = {
  name: 'Duo Developer',
  email: 'duo@example.com',
  date: '2025-01-10T10:00:00Z',
  avatarUrl: defaultAvatarUrl,
  webPath: '/duo-developer',
};
const committer = {
  name: 'Sidney Roland',
  email: 'sidney@example.com',
  date: '2026-01-10T10:00:00Z',
  avatarUrl: defaultAvatarUrl,
};
const longName = 'Incredibly long user name that will truncate before the time';

const Template = (_, { argTypes }) => ({
  components: { CommitAttribution },
  props: Object.keys(argTypes),
  template: '<div class="gl-w-62"><commit-attribution v-bind="$props" /></div>',
});

export const Inline = Template.bind({});
Inline.args = { author, committer };

export const InlineSamePerson = Template.bind({});
InlineSamePerson.args = { author, committer: { ...author } };

export const InlineSameTime = Template.bind({});
InlineSameTime.args = { author, committer: { ...committer, date: '2025-01-10T12:00:00Z' } };

export const InlineLongNames = Template.bind({});
InlineLongNames.args = {
  author: { ...author, name: longName },
  committer: { ...committer, name: longName },
};

export const Stacked = Template.bind({});
Stacked.args = { author, committer, layout: 'stacked' };

export const StackedSameTime = Template.bind({});
StackedSameTime.args = {
  author,
  committer: { ...committer, date: '2025-01-10T12:00:00Z' },
  layout: 'stacked',
};

export const StackedLongNames = Template.bind({});
StackedLongNames.args = {
  author: { ...author, name: longName },
  committer: { ...committer, name: longName },
  layout: 'stacked',
};
