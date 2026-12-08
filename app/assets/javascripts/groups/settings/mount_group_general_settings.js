import { parseBoolean } from '@gitlab/frontend-utils';
import { initVueApp } from '~/lib/utils/vue3compat/init_vue_app';
import GroupGeneralSettings from './components/group_general_settings.vue';

export default () => {
  const el = document.getElementById('js-group-general-settings');

  if (!el) {
    return null;
  }

  const {
    groupId,
    groupName,
    groupDescription,
    groupAvatarUrl,
    groupAvatarRemovable,
    maxDescriptionLength,
    formAction,
    groupPath,
    groupReadmePath,
    readmeProjectPath,
    canEditRepositorySizeLimit,
    repositorySizeLimitValue,
    repositorySizeLimitLfsEnabled,
    showRepositorySizeLimitCta,
    servicePingSettingsPath,
    visibilityLevel,
    canChangeVisibilityLevel,
    publicVisibilityBillingPath,
    disabledVisibilityLevels,
  } = el.dataset;

  const parseJson = (value, fallback) => (value ? JSON.parse(value) : fallback);

  return initVueApp({
    el,
    name: 'GroupGeneralSettingsRoot',
    component: GroupGeneralSettings,
    props: {
      groupId: parseInt(groupId, 10),
      groupName,
      groupDescription: groupDescription || '',
      groupAvatarUrl: groupAvatarUrl || '',
      groupAvatarRemovable: parseBoolean(groupAvatarRemovable),
      maxDescriptionLength: parseInt(maxDescriptionLength, 10),
      formAction,
      groupPath,
      groupReadmePath: groupReadmePath || '',
      readmeProjectPath: readmeProjectPath || '',
      canEditRepositorySizeLimit: parseBoolean(canEditRepositorySizeLimit),
      repositorySizeLimitValue: repositorySizeLimitValue
        ? parseInt(repositorySizeLimitValue, 10)
        : null,
      repositorySizeLimitLfsEnabled: parseBoolean(repositorySizeLimitLfsEnabled),
      showRepositorySizeLimitCta: parseBoolean(showRepositorySizeLimitCta),
      servicePingSettingsPath: servicePingSettingsPath || '',
      visibilityLevel: parseInt(visibilityLevel, 10),
      canChangeVisibilityLevel: parseBoolean(canChangeVisibilityLevel),
      publicVisibilityBillingPath: publicVisibilityBillingPath || '',
      disabledVisibilityLevels: parseJson(disabledVisibilityLevels, {}),
    },
  });
};
