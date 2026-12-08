import MockAdapter from 'axios-mock-adapter';
import axios from '~/lib/utils/axios_utils';
import UserAvatar from './user_avatar.vue';

export default {
  component: UserAvatar,
  title: 'vue_shared/access_tokens/components/user_avatar',
};

const Template = (args, { argTypes }) => ({
  components: { UserAvatar },
  props: Object.keys(argTypes),
  created() {
    this.mock = new MockAdapter(axios, { onNoMatch: 'passthrough' });
    this.mock.onGet(/\/api\/.*\/users\/1/).reply(200, {
      id: 1,
      name: 'Jane Doe',
      username: 'janedoe',
      avatar_url: 'https://gitlab.com/uploads/-/system/user/avatar/1/avatar.png',
    });
    this.mock.onGet(/\/api\/.*\/users\/2/).reply(() => new Promise(() => {}));
  },
  beforeUnmount() {
    this.mock.restore();
  },
  template: '<user-avatar v-bind="$props" />',
});

export const Default = Template.bind({});
Default.args = {
  id: 1,
};

export const Loading = Template.bind({});
Loading.args = {
  id: 2,
};
