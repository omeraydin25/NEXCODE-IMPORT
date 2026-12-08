import { s__ } from '~/locale';
import { ACTION_ASK_USER, ACTION_BLOCK } from './actions';
import { RULE_AI_TOOL_CALL_CONTROL } from './rules';

// Translated text for the built-in tool call presets, keyed by preset id. The gem catalog
// can't use gettext, so it serves English only. A preset missing here keeps that English.
export const TOOL_CALL_PRESET_TEXT = {
  command_publish_artifacts: {
    name: s__('PolicyStore|Prevent publishing artifacts from a developer machine'),
    description: s__(
      'PolicyStore|Blocks commands that publish packages or images, such as npm publish, cargo publish, gem push, twine upload, docker push and helm push.',
    ),
    message: s__(
      'PolicyStore|Publishing artifacts from a developer machine is blocked. Publish from a CI/CD pipeline instead.',
    ),
  },
  file_agent_configuration: {
    name: s__('PolicyStore|Agent configuration tampering'),
    description: s__(
      'PolicyStore|Blocks writing, editing or deleting agent configuration, so an agent cannot loosen its own guardrails.',
    ),
    message: s__('PolicyStore|Changing AI agent configuration is blocked.'),
  },
  file_change_ci_definitions: {
    name: s__('PolicyStore|Confirm before changing CI pipeline definitions'),
    description: s__(
      'PolicyStore|Asks before writing or editing GitLab CI/CD and GitHub Actions pipeline definitions.',
    ),
    message: s__('PolicyStore|The agent wants to change a CI/CD pipeline definition. Allow it?'),
  },
  file_cloud_provider_credentials: {
    name: s__('PolicyStore|Cloud provider credentials'),
    description: s__(
      'PolicyStore|Blocks any operation on AWS, Azure and Google Cloud credential directories.',
    ),
    message: s__('PolicyStore|Access to cloud provider credentials is blocked.'),
  },
  file_container_and_cluster_credentials: {
    name: s__('PolicyStore|Container registry and cluster credentials'),
    description: s__(
      'PolicyStore|Blocks any operation on the Docker configuration, the .kube directory and the Helm configuration.',
    ),
    message: s__('PolicyStore|Access to container registry and cluster credentials is blocked.'),
  },
  file_cryptocurrency_wallets: {
    name: s__('PolicyStore|Cryptocurrency wallet data'),
    description: s__(
      'PolicyStore|Blocks any operation on MetaMask, Phantom, Solflare, Electrum and Exodus wallet data.',
    ),
    message: s__('PolicyStore|Access to cryptocurrency wallet data is blocked.'),
  },
  file_database_credentials: {
    name: s__('PolicyStore|Database credential files'),
    description: s__(
      'PolicyStore|Blocks any operation on .pgpass, .my.cnf and the .mongosh directory.',
    ),
    message: s__('PolicyStore|Access to database credential files is blocked.'),
  },
  file_delete_ci_definitions: {
    name: s__('PolicyStore|Deleting CI pipeline definitions'),
    description: s__(
      'PolicyStore|Blocks deleting GitLab CI/CD and GitHub Actions pipeline definitions.',
    ),
    message: s__('PolicyStore|Deleting CI/CD pipeline definitions is blocked.'),
  },
  file_deployment_and_platform_tokens: {
    name: s__('PolicyStore|Deployment and platform tokens'),
    description: s__(
      'PolicyStore|Blocks any operation on GitHub CLI, glab, Fly.io, Heroku and Vercel credential locations.',
    ),
    message: s__('PolicyStore|Access to deployment and platform tokens is blocked.'),
  },
  file_environment_and_secret_files: {
    name: s__('PolicyStore|Environment and secret files'),
    description: s__(
      'PolicyStore|Blocks reading .env files, .dev.vars, secrets directories, config/database.yml, .netrc and files named for secrets or credentials.',
    ),
    message: s__('PolicyStore|Reading environment and secret files is blocked.'),
  },
  file_git_configuration_and_credentials: {
    name: s__('PolicyStore|Git configuration and stored credentials'),
    description: s__(
      'PolicyStore|Blocks any operation on .gitconfig, .git-credentials, .git/config and the user Git configuration directory.',
    ),
    message: s__('PolicyStore|Access to Git configuration and stored credentials is blocked.'),
  },
  file_package_registry_tokens: {
    name: s__('PolicyStore|Package registry tokens'),
    description: s__(
      'PolicyStore|Blocks any operation on Cargo, PyPI, RubyGems and npm credential files.',
    ),
    message: s__('PolicyStore|Access to package registry tokens is blocked.'),
  },
  file_private_keys_and_certificates: {
    name: s__('PolicyStore|Private keys and certificates'),
    description: s__('PolicyStore|Blocks reading .key, .pem, .p12, .pfx and .crt files.'),
    message: s__('PolicyStore|Reading private keys and certificates is blocked.'),
  },
  file_secret_manager_tokens: {
    name: s__('PolicyStore|Secret manager and password manager tokens'),
    description: s__(
      'PolicyStore|Blocks any operation on Vault tokens and the 1Password and Bitwarden CLI configuration.',
    ),
    message: s__('PolicyStore|Access to secret manager and password manager tokens is blocked.'),
  },
  file_shell_history: {
    name: s__('PolicyStore|Shell history'),
    description: s__(
      'PolicyStore|Blocks any operation on shell and database client history files.',
    ),
    message: s__('PolicyStore|Access to shell history is blocked.'),
  },
  file_shell_startup_files: {
    name: s__('PolicyStore|Shell startup files'),
    description: s__(
      'PolicyStore|Blocks writing, editing or deleting shell startup files, which prevents persistence on the machine.',
    ),
    message: s__('PolicyStore|Changing shell startup files is blocked.'),
  },
  file_signing_keys_and_keychains: {
    name: s__('PolicyStore|Signing keys and OS keychains'),
    description: s__(
      'PolicyStore|Blocks any operation on the .gnupg directory, macOS keychains and Linux keyrings.',
    ),
    message: s__('PolicyStore|Access to signing keys and OS keychains is blocked.'),
  },
  file_ssh_keys_and_configuration: {
    name: s__('PolicyStore|SSH keys and configuration'),
    description: s__('PolicyStore|Blocks any operation on files in the home .ssh directory.'),
    message: s__('PolicyStore|Access to SSH keys and configuration is blocked.'),
  },
  file_terraform_credentials: {
    name: s__('PolicyStore|Terraform credentials'),
    description: s__(
      'PolicyStore|Blocks any operation on .terraformrc and the .terraform.d directory.',
    ),
    message: s__('PolicyStore|Access to Terraform credentials is blocked.'),
  },
  mcp_known_malicious_servers: {
    name: s__('PolicyStore|Known-malicious MCP servers'),
    description: s__('PolicyStore|Blocks calls to MCP servers reported as malicious.'),
    message: s__(
      'PolicyStore|Calls to this MCP server are blocked because it is reported as malicious.',
    ),
  },
  mcp_risky_database_calls: {
    name: s__('PolicyStore|Risky database tool calls'),
    description: s__(
      'PolicyStore|Asks before calls to database MCP tools whose input contains destructive statements such as DELETE or DROP.',
    ),
    message: s__(
      'PolicyStore|The agent wants to run a destructive database statement through an MCP tool. Allow it?',
    ),
  },
};

export const localizeToolCallPreset = (preset) => {
  const text = TOOL_CALL_PRESET_TEXT[preset.id];

  return text ? { ...preset, ...text } : preset;
};

/**
 * Fills an empty Block or Ask user message with the message of the first picked preset
 * that defaults to that action.
 *
 * @param {Object} policyData - The wizard's policy data.
 * @param {Object[]} toolCallPresets - The policy store's localized tool call presets.
 * @returns {Object} The policy data, with any prefilled messages.
 */
export const prefillToolCallMessages = (policyData, toolCallPresets) => {
  // Switching the trigger or removing the rule leaves its config behind in `ruleConfigs`.
  const presetIds = policyData.rules?.includes(RULE_AI_TOOL_CALL_CONTROL)
    ? (policyData.ruleConfigs?.[RULE_AI_TOOL_CALL_CONTROL]?.presets ?? [])
    : [];
  const picked = presetIds.map((id) => toolCallPresets.find((preset) => preset.id === id));

  const prefills = (policyData.actions ?? [])
    .filter((id) => [ACTION_BLOCK, ACTION_ASK_USER].includes(id))
    .filter((id) => !policyData.actionConfigs?.[id]?.message)
    .map((id) => [id, picked.find((preset) => preset?.action === id)?.message])
    .filter(([, message]) => message);

  if (!prefills.length) return policyData;

  return {
    ...policyData,
    actionConfigs: prefills.reduce(
      (configs, [id, message]) => ({ ...configs, [id]: { ...configs[id], message } }),
      { ...policyData.actionConfigs },
    ),
  };
};
