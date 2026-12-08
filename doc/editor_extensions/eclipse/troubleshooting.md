---
stage: AI Clients
group: Developer Clients
info: To determine the technical writer assigned to the Stage/Group associated with this page, see <https://handbook.gitlab.com/handbook/marketing/product-and-technical-marketing/technical-writing/#assignments>
description: Connect and use GitLab Duo in Eclipse.
title: Troubleshooting Eclipse
---

{{< details >}}

- Tier: [Free](../../subscriptions/gitlab_credits.md#for-the-free-tier), Premium, Ultimate
- Offering: GitLab.com, GitLab Self-Managed, GitLab Dedicated
- Status: Beta

{{< /details >}}

{{< history >}}

- [Changed](https://gitlab.com/gitlab-org/editor-extensions/gitlab-eclipse-plugin/-/issues/163) from experiment to beta in GitLab 17.11.
- Access to GitLab Duo Non-Agentic Chat removed for GitLab Duo Core customers on May 21, 2026 as part of GitLab 19.0, with a feature flag named `no_duo_classic_for_duo_core_users`. Enabled by default.
- Feature flag `no_duo_classic_for_duo_core_users` [removed](https://gitlab.com/gitlab-org/gitlab/-/merge_requests/276794) in GitLab 19.7.

{{< /history >}}

> [!disclaimer]

If the steps on this page don't solve your problem, check the
[list of open issues](https://gitlab.com/gitlab-org/editor-extensions/gitlab-eclipse-plugin/-/issues/?sort=created_date&state=opened&first_page_size=100)
in the Eclipse plugin's project. If an issue matches your problem, update the issue.
If no issues match your problem, [create a new issue](https://gitlab.com/gitlab-org/editor-extensions/gitlab-eclipse-plugin/-/issues/new) with the [required information for support](#required-information-for-support).

## Review the error log

1. In the menu bar of your IDE, select {{< external-ui text="Window" >}}.
1. Expand {{< external-ui text="Show View" >}}, then select {{< external-ui text="Error Log" >}}.
1. Search for errors referencing the `gitlab-eclipse-plugin` plugins.

## Locate the Eclipse workspace log file

The Eclipse workspace log file, named `.log`, is located in the directory `<your-eclipse-workspace>/.metadata`.

## Enable debug logs for the GitLab Language Server

To enable debug logs for the GitLab Language Server:

1. In your IDE, open preferences:
   - For macOS, select {{< external-ui text="Eclipse" >}} > {{< external-ui text="Settings" >}}.
   - For Windows or Linux, select {{< external-ui text="Window" >}} > {{< external-ui text="Preferences" >}}.
1. In the left sidebar, select {{< external-ui text="GitLab Duo" >}}.
1. From the {{< external-ui text="Language Server Log Level" >}} dropdown list, select {{< external-ui text="Debug" >}}.
1. Select {{< external-ui text="Apply and Close" >}}.

The debug logs are available in the `language_server.log` file. To view this file, either:

- Go to the following directory. Replace `<drive>` and `<user>` with the appropriate
  values:
  - For macOS: `/Users/<user>/eclipse-workspace/.metadata/.plugins/com.gitlab.eclipse.gitlab-eclipse-plugin`
  - For Windows: `<drive>:\Users\<user>\eclipse-workspace\.metadata\.plugins\com.gitlab.eclipse.gitlab-eclipse-plugin`
  - For Linux: `/home/<user>/eclipse-workspace/.metadata/.plugins/com.gitlab.eclipse.gitlab-eclipse-plugin`
- Open the {{< external-ui text="Error Log" >}}. Search for the log `Language server logs saved to: <file>.` where `<file>` is
  the absolute path to the `language_server.log` file.

## Required information for support

When creating a support request, provide the following information, if applicable:

1. Your Eclipse and GitLab for Eclipse plugin versions.
   1. Open the {{< external-ui text="About Eclipse" >}} dialog in your IDE.
      - For macOS, select {{< external-ui text="Eclipse" >}} > {{< external-ui text="About Eclipse" >}}.
      - For Windows or Linux, select {{< external-ui text="Help" >}} > {{< external-ui text="About Eclipse IDE" >}}.
   1. Copy the {{< external-ui text="Version" >}} value from the dialog for your Eclipse version.
   1. Select {{< external-ui text="Installation Details" >}}.
   1. Locate {{< external-ui text="GitLab for Eclipse" >}} and copy the {{< external-ui text="Version" >}} value for your plugin version.
1. Your operating system.
1. Your GitLab offering: GitLab.com, GitLab Self-Managed, or GitLab Dedicated.
1. Whether you use a proxy.
1. Whether you use a self-signed certificate.
1. The Eclipse workspace logs.
1. The debug logs from the Language Server.
1. A video or screenshot of the issue.
1. The steps to reproduce the issue.
1. The steps you tried to resolve the issue.

## Certificate errors

If your machine connects to your GitLab instance through a proxy, you might encounter
SSL certificate errors in Eclipse. GitLab Duo attempts to detect certificates in your system store.
The Language Server cannot do this. If you see errors from the Language Server
about certificates, specify a Certificate Authority (CA) certificate.

To specify a CA certificate:

1. In the lower-right corner of your IDE, select the GitLab icon.
1. In the dialog, select {{< external-ui text="Show Settings" >}}. This opens the {{< external-ui text="GitLab Duo" >}} preferences page.
1. Under {{< external-ui text="Language Server" >}}, for {{< external-ui text="CA certificate" >}}, select {{< external-ui text="Browse" >}} and choose your `.pem` file with CA certificates.
1. Select {{< external-ui text="Apply and Close" >}}.

### Ignore certificate errors

If GitLab Duo still fails to connect, you might need to
ignore certificate errors. You might see errors in the GitLab Language Server logs after you enable
debug mode:

```plaintext
2024-10-31T10:32:54:165 [error]: fetch: request to https://gitlab.com/api/v4/personal_access_tokens/self failed with:
request to https://gitlab.com/api/v4/personal_access_tokens/self failed, reason: unable to get local issuer certificate
FetchError: request to https://gitlab.com/api/v4/personal_access_tokens/self failed, reason: unable to get local issuer certificate
```

> [!warning]
> Ignoring certificate errors turns off a security check. These errors can alert you to a
> security breach. Enable this setting only if you are certain the proxy causes the problem.
> If you have a CA certificate, specify it instead.

Prerequisites:

- You verified the certificate chain in your system browser or your machine's administrator
  confirmed that this error is safe to ignore.

To ignore certificate errors:

1. In your IDE, open preferences:
   - For macOS, select {{< external-ui text="Eclipse" >}} > {{< external-ui text="Settings" >}}.
   - For Windows or Linux, select {{< external-ui text="Window" >}} > {{< external-ui text="Preferences" >}}.
1. In the left sidebar, select {{< external-ui text="GitLab Duo" >}}.
1. Confirm your default browser trusts the {{< external-ui text="URL to GitLab instance" >}} value.
1. Select the {{< external-ui text="Ignore Certificate Errors" >}} checkbox.
1. Select {{< external-ui text="Verify Setup" >}}.
1. Select {{< external-ui text="Apply and Close" >}}.
