---
stage: AI Clients
group: Developer Clients
info: To determine the technical writer assigned to the Stage/Group associated with this page, see <https://handbook.gitlab.com/handbook/marketing/product-and-technical-marketing/technical-writing/#assignments>
description: Use the GitLab for VS Code extension to handle common GitLab tasks directly in VS Code.
title: Install and set up the GitLab for VS Code extension
---

To use the GitLab for VS Code extension, install the extension, connect to GitLab, and then
configure it as needed.

## Install the extension

Choose the installation method that meets your needs:

- For standard VS Code, install from the [Visual Studio Marketplace](https://marketplace.visualstudio.com/items?itemName=GitLab.gitlab-workflow).
- For unofficial VS Code versions, install from [Open VSX Registry](https://open-vsx.org/extension/GitLab/gitlab-workflow).
- For secure local development, install in a Visual Studio Code Dev Container.

### Install in a Visual Studio Code Dev Container

For added security, set up the extension and use GitLab Duo in a containerized development
environment using [VS Code Dev Containers](https://code.visualstudio.com/docs/devcontainers/containers).

Prerequisites:

- [Docker](https://www.docker.com/products/docker-desktop/) is installed and running.
- The Visual Studio Code [Dev Containers](https://marketplace.visualstudio.com/items?itemName=ms-vscode-remote.remote-containers)
  extension is installed in VS Code.

To install the extension in a VS Code Dev Container:

1. Run the {{< external-ui text="Dev Containers: Add Dev Container Configuration Files" >}} command from the Command
   Palette.
1. Add the GitLab extension to the configuration file:

   ```json
   // .devcontainer/devcontainer.json
   {
   "name": "My Project",
   "image": "mcr.microsoft.com/devcontainers/base:ubuntu",
   "customizations": {
      "vscode": {
         "extensions": [
         "GitLab.gitlab-workflow"
         ]
      }
   }
   }
   ```

1. Run the {{< external-ui text="Dev Containers: Open Folder in Container" >}} command to open your project in a VS Code
   Dev Container. VS Code automatically installs the extension inside the container.

## Connect to GitLab

After you install the extension, authenticate and then connect your project to a repository on
GitLab.

### Authenticate with GitLab

{{< history >}}

- [Introduced](https://gitlab.com/gitlab-org/gitlab-vscode-extension/-/blob/main/CHANGELOG.md#release--6470-2025-09-26) OAuth authentication for GitLab Self-Managed and GitLab Dedicated in GitLab for VS Code 6.47.0 during the GitLab 18.3 release.

{{< /history >}}

Prerequisites:

- A [personal access token (PAT)](../../user/profile/personal_access_tokens.md#create-a-personal-access-token) with the `api` scope, if you use PAT authentication.
- For OAuth authentication on GitLab Self-Managed or GitLab Dedicated, the ID of an
  [OAuth application for VS Code](../../administration/settings/editor_extensions.md#vs-code).

To authenticate with GitLab:

1. If you use OAuth on GitLab Self-Managed or GitLab Dedicated, configure the OAuth application login:
   1. In VS Code, select {{< external-ui text="View" >}} > {{< external-ui text="Command Palette" >}}.
   1. Type `Preferences: Open User Settings` and press <kbd>Enter</kbd>.
   1. Select {{< external-ui text="Settings" >}} > {{< external-ui text="Extensions" >}} > {{< external-ui text="GitLab" >}} > {{< external-ui text="Authentication" >}}.
   1. Under {{< external-ui text="OAuth Client IDs" >}}, select {{< external-ui text="Add Item" >}}.
   1. Select {{< external-ui text="Key" >}} and enter the GitLab instance URL.
   1. Select {{< external-ui text="Value" >}} and enter the OAuth client ID.
1. In VS Code, select {{< external-ui text="View" >}} > {{< external-ui text="Command Palette" >}}.
1. Type `GitLab: Authenticate` and press <kbd>Enter</kbd>.
1. Select your GitLab instance URL from the options or enter one manually.
   - If you enter one manually, in {{< external-ui text="URL to GitLab instance" >}}, paste the full URL,
     including the `http://` or `https://`. Press <kbd>Enter</kbd> to confirm.
1. Select an authentication method, {{< external-ui text="OAuth" >}} or {{< external-ui text="Personal Access Token" >}}.
   - For OAuth, follow the prompts to sign in and authenticate.
   - For PAT, follow the prompts to create a token or enter an existing one to authenticate.

The extension matches your Git repository remote URL with the GitLab instance URL you specified
for your token. If you have multiple accounts or projects, you can choose the one you want to use.

> [!note]
> If your GitLab instance or network uses a custom SSL setup,
> you can configure the extension to support self-signed certificates. For more information, see
> [using the extension with self-signed certificates](ssl.md#use-a-self-signed-ssl-certificate).

### Configure with environment variables

{{< history >}}

- Support for `GITLAB_HOST` and `GITLAB_TOKEN` [introduced](https://gitlab.com/gitlab-org/gitlab-vscode-extension/-/releases/v7.4.3) in GitLab for VS Code 7.4.3, during the GitLab 19.6 release.

{{< /history >}}

Use environment variables to configure the extension when you:

- Delete your VS Code storage often, such as in Gitpod containers.
  Environment variables persist across storage deletions.
- Configure developer machines centrally and want to use the same variables as the
  [GitLab CLI](https://docs.gitlab.com/cli/).

The extension reads two sets of variables. The extension does not combine variables from
different sets. For example, the extension never sends `GITLAB_TOKEN` to
`GITLAB_WORKFLOW_INSTANCE_URL`. If you set variables from both sets, the `GITLAB_WORKFLOW_*`
variables take priority.

The extension, the GitLab CLI, and the GitLab Duo plugin for JetBrains IDEs all read
`GITLAB_HOST` and `GITLAB_TOKEN`, so one configuration covers all three tools on your machine.
Use these variables when you can.

The token variables support a personal access token only.
To sign in with OAuth, see [sign in with a custom OAuth client](#sign-in-with-a-custom-oauth-client).

The shared variables:

| Variable       | Description |
| -------------- | ----------- |
| `GITLAB_HOST`  | Your GitLab instance URL or hostname. For example, `https://gitlab.example.com`. If you omit `http://` or `https://`, the extension uses `https://`. |
| `GITLAB_TOKEN` | Your personal access token for `GITLAB_HOST`. |

The variables that only the extension reads:

| Variable                       | Description |
| ------------------------------ | ----------- |
| `GITLAB_WORKFLOW_INSTANCE_URL` | Your GitLab instance URL, including `http://` or `https://`. For example, `https://gitlab.com`. |
| `GITLAB_WORKFLOW_TOKEN`        | Your personal access token for `GITLAB_WORKFLOW_INSTANCE_URL`. |
| `GITLAB_WORKFLOW_TOKEN_FILE`   | The path to a file with your personal access token on the first line. The extension uses the file only when `GITLAB_WORKFLOW_TOKEN` is not set. |

To configure the extension with environment variables:

1. Choose the shared variables or the extension-only variables.
1. In your shell, system, or container, set the variables:
   - For the shared variables, set `GITLAB_HOST` and `GITLAB_TOKEN`.
   - For the extension-only variables, set `GITLAB_WORKFLOW_INSTANCE_URL` and either
     `GITLAB_WORKFLOW_TOKEN` or `GITLAB_WORKFLOW_TOKEN_FILE`.
1. Start or restart VS Code.

After you start VS Code, the extension behaves as follows:

- If you add an account in the extension, for any GitLab instance, the extension stops using
  `GITLAB_TOKEN`.
- The account from the `GITLAB_WORKFLOW_*` variables stays available, even for the same GitLab instance.
  If both accounts are for the same instance, the extension cannot choose between them.
  The status bar shows {{< external-ui text="Multiple GitLab Accounts" >}} until you select one.
  To choose which account to use, see [switch accounts](#switch-accounts).

To avoid sharing a personal access token with other tools, [authenticate with OAuth](#authenticate-with-gitlab) instead.

### Sign in with a custom OAuth client

{{< history >}}

- [Introduced](https://gitlab.com/gitlab-org/gitlab-vscode-extension/-/releases/v7.11.0) in GitLab for VS Code 7.11.0, during the GitLab 19.7 release.

{{< /history >}}

You can configure your own OAuth application for a single GitLab instance.
Use this option in browser-based editors, where the `vscode://` URI scheme cannot receive the
OAuth redirect.

Prerequisites:

- An OAuth application
  ([user-owned](../../integration/oauth_provider.md#create-a-user-owned-application),
  [group-owned](../../integration/oauth_provider.md#create-a-group-owned-application), or
  [instance-wide](../../integration/oauth_provider.md#create-an-instance-wide-application)) with:
  - **Confidential** cleared.
  - The `api` scope.
  - A redirect URI of `vscode://gitlab.gitlab-workflow/authentication`, for desktop VS Code.
  - A redirect URI of your redirect proxy, for browser-based editors.
- For browser-based editors, a redirect proxy that forwards the OAuth redirect back to the editor.

To sign in with a custom OAuth client:

1. In your shell, system, or container, set `GITLAB_WORKFLOW_INSTANCE_URL` and these variables:
   - `GITLAB_WORKFLOW_OAUTH_CLIENT_ID`: The application ID of your OAuth application.
     It replaces the OAuth client for that instance, including the bundled `https://gitlab.com`
     client.
     Other instances keep their configured or bundled clients.
   - `GITLAB_WORKFLOW_OAUTH_REDIRECT_URI`: The redirect URI of a proxy that forwards the OAuth
     redirect back to the editor.
     Register it as a redirect URI of your OAuth application.
     Required in browser-based editors.
     Do not set it in desktop VS Code, where the callback URI uses `vscode://`, not `https`.
1. Start or restart VS Code.
1. Sign in with OAuth.

When `GITLAB_WORKFLOW_OAUTH_CLIENT_ID` replaces a configured client, the extension logs a
warning at sign-in.

Each account stores the OAuth client ID it was created with.
Token refresh keeps using that client ID and does not go through the redirect proxy.
If you change `GITLAB_WORKFLOW_OAUTH_CLIENT_ID`, existing accounts for that instance keep
refreshing with their original client.
Only new sign-ins use the new client ID.

#### OAuth redirect proxy requirements

If you set `GITLAB_WORKFLOW_OAUTH_REDIRECT_URI`, the `state` parameter that the extension sends
to GitLab is not the plain anti-cross-site request forgery (CSRF) token.
The `state` value is the base64url encoding, without padding, of this JSON object:

```json
{ "s": "<anti-CSRF state>", "c": "<callback URI>" }
```

The callback URI is where the editor expects the browser to return after authorization.
It appears in GitLab logs, proxy logs, and browser history.
Do not include secrets in it, such as session tokens.
Your proxy must:

1. Check that the callback URI uses `https` and points to an editor that the authenticated user owns.
   If the proxy does not sign users in, check the callback URI against an allowlist of editor URIs instead.
1. Redirect to the callback URI, keeping its existing query parameters, and add:
   - `state`: The anti-CSRF state from `s`, not the whole encoded state.
   - `code`: The authorization code. If GitLab returns an `error` instead, forward `error`
     and `error_description`.

> [!warning]
> A proxy that does not validate the callback URI is an open redirect that leaks authorization
> codes.

### Connect to your repository

To connect to your GitLab repository from VS Code:

1. In VS Code, on the top menu, select {{< external-ui text="Terminal" >}} > {{< external-ui text="New Terminal" >}}.
1. Clone your repository: `git clone <repository>`.
1. Change to the directory where your repository was cloned and check out your branch:
   `git checkout <branch_name>`.
1. Ensure your project is selected:
   1. In the left sidebar, select {{< external-ui text="GitLab" >}} ({{< icon name="tanuki" >}}).
   1. Select the project name. If you have multiple projects, select the one you want to work with.
1. In the terminal, ensure your repository is configured with a remote: `git remote -v`. The results
   should look similar to:

   ```plaintext
   origin  git@gitlab.com:gitlab-org/gitlab.git (fetch)
   origin  git@gitlab.com:gitlab-org/gitlab.git (push)
   ```

   If no remote is defined, or you have multiple remotes:

   1. In the left sidebar, select {{< external-ui text="Source Control" >}} ({{< icon name="branch" >}}).
   1. On the {{< external-ui text="Source Control" >}} label, right-click and select {{< external-ui text="Repositories" >}}.
   1. Next to your repository, select the ellipsis ({{< icon name=ellipsis_h >}}), then
      {{< external-ui text="Remote" >}} > {{< external-ui text="Add Remote" >}}.
   1. Select {{< external-ui text="Add remote from GitLab" >}}.
   1. Choose a remote.

The extension shows information in the VS Code status bar if both:

- Your project has a pipeline for the last commit.
- Your current branch is associated with a merge request.

## Configure the extension

Change which account and project the extension uses, turn GitLab Duo features on or off,
and set your telemetry level.

### Manage accounts and projects

After you authenticate and connect to your repository, the extension chooses your GitLab account
and project from your Git repository configuration. If you use multiple accounts or projects,
use these tasks to switch accounts and to select or change the project.

#### Switch accounts

The extension uses one account for each [VS Code workspace](https://code.visualstudio.com/docs/editing/workspaces/workspaces)
(window). It automatically selects the account when:

- You authenticate with only one GitLab account in the extension.
- All workspaces in your VS Code window use the same GitLab account, based on the `git remote`
  configuration.

If multiple GitLab accounts exist and the extension cannot determine which account to use, it adds
{{< external-ui text="Multiple GitLab Accounts" >}} ({{< icon name="question-o" >}}) to the status bar. To select a GitLab
account, select the status bar item and follow the prompts.

Alternatively, you can use the Command Palette:

1. In VS Code, select {{< external-ui text="View" >}} > {{< external-ui text="Command Palette" >}}.
1. Run the command `GitLab: Select Account for this Workspace`.
1. Select an account from the list.

#### Select a project

The extension uses your Git repository remote to determine which GitLab project to associate with
your VS Code workspace.

When your Git repository has multiple remotes that point to different GitLab projects, the extension
cannot determine which one to use. For example:

- `origin`: `git@gitlab.com:gitlab-org/gitlab-vscode-extension.git`
- `personal-fork`: `git@gitlab.com:myusername/gitlab-vscode-extension.git`

In these cases, the extension adds a {{< external-ui text="(multiple projects, click to select)" >}} label to the {{< external-ui text="Issues and Merge Requests" >}} view.

To select a project:

1. In the left sidebar, select {{< external-ui text="GitLab" >}} ({{< icon name="tanuki" >}}).
1. Expand {{< external-ui text="Issues and Merge Requests" >}}.
1. Select the line containing {{< external-ui text="(multiple projects, click to select)" >}}.
1. Select a project from the list.

The {{< external-ui text="Issues and Merge Requests" >}} list updates with your selected project's information.

#### Change the project

To change your project selection:

1. In the left sidebar, select {{< external-ui text="GitLab" >}} ({{< icon name="tanuki" >}}).
1. Expand {{< external-ui text="Issues and Merge Requests" >}}.
1. Select the project.
1. Next to the project name, select {{< external-ui text="Clear Selected Project" >}}
   ({{< icon name="close-xs" >}}).

### Configure GitLab Duo

GitLab Duo features are enabled by default in VS Code when you meet the following prerequisites.

For all features:

- You have GitLab Duo [turned on](../../user/gitlab_duo/turn_on_off.md).
- Your project is in a [group namespace](../../user/namespace/_index.md).
- You have a [default GitLab Duo namespace](../../user/profile/preferences.md#namespace-resolution-in-your-local-environment)
  set or have a project open that has GitLab Duo access.

For specific features:

- For agentic features, you meet the prerequisites for [GitLab Duo Agent Platform](../../user/duo_agent_platform/_index.md#prerequisites).
- For flows, you have [foundational flows turned on](../../user/duo_agent_platform/flows/foundational_flows/_index.md#turn-foundational-flows-on-or-off).
- For agents, you have [foundational agents turned on](../../user/duo_agent_platform/agents/foundational_agents/_index.md#turn-foundational-agents-on-or-off)
  and [custom agents turned on](../../user/duo_agent_platform/agents/custom.md#turn-on-an-agent), as
  needed.

To approve Agentic Chat tools once per session instead of individually,
see [tool approvals](../../user/gitlab_duo_chat/agentic_chat.md#tool-approvals).

#### Turn Code Suggestions on or off

Prerequisites:

- Meet the [Code Suggestions prerequisites](../../user/project/repository/code_suggestions/set_up.md#prerequisites).

To turn Code Suggestions on or off in VS Code:

1. In VS Code, open the Settings editor.
1. Select {{< external-ui text="Extensions" >}} > {{< external-ui text="GitLab" >}} > {{< external-ui text="GitLab Duo" >}}.
1. Under {{< external-ui text="GitLab › Duo Code Suggestions: Enabled" >}}, select or clear the checkbox.
1. Optional. To turn off Code Suggestions for specific languages, see
   [manage languages for Code Suggestions](../../user/project/repository/code_suggestions/supported_extensions.md#manage-languages-for-code-suggestions).

Alternatively, you can [set `gitlab.duoCodeSuggestions.enabled`](settings.md#extension-settings) in the VS Code `settings.json` file.

#### Use Code Suggestions outside a GitLab project

To use Code Suggestions in files that are not part of a GitLab project:

1. In VS Code, open the Settings editor.
1. Select {{< external-ui text="Extensions" >}} > {{< external-ui text="GitLab" >}} > {{< external-ui text="GitLab Duo" >}} > {{< external-ui text="GitLab › Duo: Enabled Without GitLab Project" >}}.

#### Turn off GitLab Duo

To turn off GitLab Duo features in VS Code:

1. In VS Code, open the Settings editor.
1. Select {{< external-ui text="Extensions" >}} > {{< external-ui text="GitLab" >}} > {{< external-ui text="GitLab Duo" >}}.
1. Find the feature you want to turn off and clear the checkbox.

### Configure telemetry

GitLab for VS Code uses the telemetry settings in Visual Studio Code to send usage and error
information to GitLab. To turn on or customize telemetry in Visual Studio Code:

1. In VS Code, open the Settings editor.
1. Select {{< external-ui text="Application" >}} > {{< external-ui text="Telemetry" >}}.
1. For {{< external-ui text="Telemetry Level" >}}, select the data you want to share:
   - `all`: Sends usage data, general error telemetry, and crash reports.
   - `error`: Sends general error telemetry, and crash reports.
   - `crash`: Sends OS-level crash reports.
   - `off`: Disables all telemetry data in Visual Studio Code.
1. Save your changes.
