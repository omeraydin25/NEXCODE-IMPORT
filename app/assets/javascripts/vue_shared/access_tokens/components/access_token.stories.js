import { pinia } from '~/pinia/instance';
import { useAccessTokens } from '../stores/access_tokens';
import AccessToken from './access_token.vue';

export default {
  component: AccessToken,
  title: 'vue_shared/access_tokens/components/access_token',
  parameters: {
    a11y: {
      config: {
        rules: [
          // Disables 'label' rule because InputCopyToggleVisibility renders an input
          // without an associated label element in this component.
          { id: 'label', enabled: false },
        ],
      },
    },
  },
};

const createStoryWithToken = (token) => {
  return (args, { argTypes }) => {
    const store = useAccessTokens(pinia);
    store.token = token;

    return {
      components: { AccessToken },
      props: Object.keys(argTypes),
      pinia,
      template: '<access-token v-bind="$props" />',
    };
  };
};

export const Default = createStoryWithToken('feedbeef1234567890abcdef').bind({});
