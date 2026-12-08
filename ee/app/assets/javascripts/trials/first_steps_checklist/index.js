import { initSimpleApp } from '~/helpers/init_simple_app_helper';
import FirstStepsChecklist from './components/first_steps_checklist.vue';

export const initTrialFirstStepsChecklist = () =>
  initSimpleApp('#js-trial-first-steps-checklist', FirstStepsChecklist, {
    withApolloProvider: true,
    name: 'TrialFirstStepsChecklistRoot',
  });
