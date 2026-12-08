import { initSimpleApp } from '~/helpers/init_simple_app_helper';
import DuoHomeApp from './components/duo_home_app.vue';

export default () =>
  initSimpleApp('#js-duo-home-app', DuoHomeApp, {
    name: 'DuoHomeAppRoot',
    withApolloProvider: true,
  });
