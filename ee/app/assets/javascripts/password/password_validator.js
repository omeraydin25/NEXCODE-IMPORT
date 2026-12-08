import { initVueApp } from '~/lib/utils/vue3compat/init_vue_app';
import PasswordRequirementList from 'jh_else_ee/password/components/password_requirement_list.vue';

const initPasswordValidator = ({ allowNoPassword = false } = {}) => {
  const passwordInputSelector = '.js-password-complexity-validation';
  const passwordInputElement = document.querySelector(passwordInputSelector);
  const el = document.querySelector('#js-password-requirements-list');

  if (!passwordInputElement || !el) {
    return;
  }
  const ruleTypes = JSON.parse(el.dataset.ruleTypes);

  if (ruleTypes.length === 0) {
    return;
  }

  initVueApp({
    el,
    name: 'PasswordRequirementListRoot',
    component: PasswordRequirementList,
    props: {
      ruleTypes,
      allowNoPassword,
      passwordInputElement,
    },
  });
};

export default initPasswordValidator;
