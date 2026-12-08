---
stage: none
group: unassigned
info: For assistance with this Style Guide page, see <https://handbook.gitlab.com/handbook/marketing/product-and-technical-marketing/technical-writing/#assignments-to-other-projects-and-subjects>.
description: How to use shortcodes to tag UI elements in GitLab Documentation.
title: UI elements and navigation paths
---

References to UI in the documentation must:

- Use shortcodes to flag the text as UI text.
- Match the UI text itself exactly, including capitalization.
  The only exception is UI text from an external tool that's all uppercase (for example, `RECENT FLOWS`).
  In this case, use sentence case.

UI elements include:

- Buttons
- Checkboxes
- Settings
- Menus
- Pages
- Tabs

If you think the user interface text contains style mistakes,
create an issue or an MR to propose a change to the user interface text.

## Mark UI text

The `ui` and `external-ui` shortcodes flag text as a UI element. Both render as bold on
`docs.gitlab.com` and in GitLab `/help`.

To mark a UI element, use one of the shortcodes:

- For UI text from the GitLab UI itself, use `ui`:
  - Copy the string from the `locale/gitlab.pot` file. If the string has a [namespace](#namespaces), include it.
  - If the string does not exist in `gitlab.pot`, check that the documentation matches the UI.
    If the documentation is out of date, update the documentation.
    If the documentation matches the UI, the string has no exact match in `gitlab.pot`.
    For example, the string is hardcoded, uses variables, or is built from several parts.
    Use bold instead of the `ui` shortcode.
  - If the string ends in an ellipsis (`...` or `…`), do not include the ellipsis in the shortcode.
- For UI text that exists outside the GitLab UI itself, use `external-ui`.
  For example, third-party tools like VS Code in the Web IDE, and GitLab clients like the GitLab Duo CLI.
  Match the UI string as closely as you can.

GitLab UI example:

```markdown
1. In the left sidebar, select {{</* ui text="Settings" */>}} > {{</* ui text="Integrations" */>}}.
1. Select the {{</* ui text="Active" */>}} checkbox.
```

GitLab client example:

```markdown
1. In the GitLab Duo CLI, when prompted to approve a tool, select {{</* external-ui text="Approve for session" */>}}.
```

External UI example:

```markdown
1. On your Jenkins instance, select {{</* external-ui text="New Item" */>}}.
```

Example with namespaces:

```markdown
1. In the right sidebar, in the {{</* ui text="WorkItem|Iteration" */>}} section, select {{</* ui text="Edit" */>}}.
```

A CI/CD job checks every `ui` string against `locale/gitlab.pot`. The job fails when
a documented UI string is not found in the `gitlab.pot` file.
The job ignores `external-ui` strings.

### Namespaces

If a UI text string has a [namespace](../../i18n/externalization.md#namespaces),
you must include it in the shortcode.

Some strings occur multiple times in the `gitlab.pot` file but with different namespaces,
or no namespace. Check if there are multiple namespaces and use the one that matches
the area of the UI mentioned in the documentation.

The namespace does not display when the page renders. For example:

- `gitlab.pot` file: `msgid "Job|Cancel"`
- Shortcode: `{{</* ui text="Job|Cancel" */>}}`
- Rendered: {{< ui text="Job|Cancel" >}}

In tables, escape the pipe with a backslash (`\|`), so the pipe doesn't split the table cell.
For example: `{{</* ui text="Job\|Cancel" */>}}`.

## Navigation

When documenting how to navigate the GitLab UI:

- Always use location, then action.
  - From the {{< ui text="ProjectSettings|Project visibility" >}} dropdown list (location), select {{< ui text="ProjectSettings|Public" >}} (action).
- Be brief and specific. For example:
  - Do: Select {{< ui text="Save" >}}.
  - Do not: Select {{< ui text="Save" >}} for the changes to take effect.
- If a step must include a reason, start the step with it. This helps the user scan more quickly.
  - Do: To view the changes, in the merge request, select the link.
  - Do not: Select the link in the merge request to view the changes.

### Names for UI elements

In the GitLab UI, use the following names:

![Wireframe of a typical GitLab application page composition.](img/layout_external_names_v18_6.svg)

1. **Top bar**
1. **Left sidebar**: The navigation sidebar on the left of the user interface.
   - Do not use the phrase `the Explore menu` or `the Your work sidebar`. Instead, use `the left sidebar`.
1. **... panel**: Based on the primary context. For example, if the context is a merge request, refer to it as the **merge request panel**.
1. **Details panel**: Supports the primary context. Specific to the selected issue or epic.
1. **GitLab Duo panel**
1. **GitLab Duo sidebar**

The **right sidebar** is the navigation sidebar on the right of the user interface,
specific to an open issue, merge request, or epic.

With the exception of **GitLab Duo**, use lowercase for all above terms.

Additional guidance for individual UI elements is in [the word list](word_list.md).

### How to write navigation task steps

To be consistent, use these examples to write navigation steps in a task topic.
Although alternative steps might exist, including items pinned by default,
use these steps instead.

To open project settings:

```markdown
1. In the top bar, select {{</* ui text="Search or go to" */>}} and find your project.
1. In the left sidebar, select {{</* ui text="Settings" */>}} > {{</* ui text="CI/CD" */>}}.
1. Expand {{</* ui text="General pipelines" */>}}.
```

To open group settings:

```markdown
1. In the top bar, select {{</* ui text="Search or go to" */>}} and find your group.
1. In the left sidebar, select {{</* ui text="Settings" */>}} > {{</* ui text="CI/CD" */>}}.
1. Expand {{</* ui text="General pipelines" */>}}.
```

To open settings for a top-level group:

```markdown
1. In the top bar, select {{</* ui text="Search or go to" */>}} and find your group.
   This group must be at the top level.
1. In the left sidebar, select {{</* ui text="Settings" */>}} > {{</* ui text="CI/CD" */>}}.
1. Expand {{</* ui text="General pipelines" */>}}.
```

To open either project or group settings:

```markdown
1. In the top bar, select {{</* ui text="Search or go to" */>}} and find your project or group.
1. In the left sidebar, select {{</* ui text="Settings" */>}} > {{</* ui text="CI/CD" */>}}.
1. Expand {{</* ui text="General pipelines" */>}}.
```

To create a project:

```markdown
1. In the upper-right corner, select {{</* ui text="Create new" */>}} ({{</* icon name="plus" */>}}) and {{</* ui text="New project/repository" */>}}.
```

To create a group:

```markdown
1. In the upper-right corner, select {{</* ui text="Create new" */>}} ({{</* icon name="plus" */>}}) and {{</* ui text="New group" */>}}.
```

To open the **Admin** area:

```markdown
1. In the upper-right corner, select {{</* ui text="Navigation|Admin" */>}}.
1. In the left sidebar, select {{</* ui text="Settings" */>}} > {{</* ui text="CI/CD" */>}}.
```

To open the **Your work** menu item:

```markdown
1. In the top bar, select {{</* ui text="Search or go to" */>}}.
1. Select {{</* ui text="GlobalSearch|Your work" */>}}.
```

To select your avatar:

```markdown
1. In the upper-right corner, select your avatar.
```

To save the selection in some dropdown lists:

```markdown
1. Go to your issue.
1. In the right sidebar, in the {{</* ui text="WorkItem|Iteration" */>}} section, select {{</* ui text="Edit" */>}}.
1. From the dropdown list, select the iteration to associate this issue with.
1. Select any area outside the dropdown list.
```

To view all your projects:

```markdown
1. In the top bar, select {{</* ui text="Search or go to" */>}}.
1. Select {{</* ui text="Navigation|View all my projects" */>}}.
```

To view all your groups:

```markdown
1. In the top bar, select {{</* ui text="Search or go to" */>}}.
1. Select {{</* ui text="Navigation|View all my groups" */>}}.
```

### Optional steps

If a step is optional, start the step with the word `Optional` followed by a period.

For example:

```markdown
1. Optional. Enter a description for the job.
```

### Recommended steps

If a step is recommended, start the step with the word `Recommended` followed by a period.

For example:

```markdown
1. Recommended. Enter a description for the job.
```

### Documenting keyboard shortcuts and commands

Write UI instructions instead of keyboard commands when both options exist.
This guideline applies to GitLab and third-party applications, like VS Code.

Keyboard commands for GitLab are documented in [GitLab keyboard shortcuts](../../../user/shortcuts.md).

### Documenting multiple fields in one step

If the UI text sufficiently explains the fields in a section, do not include a task step for every field.
Instead, summarize multiple fields in a single task step.

Use the phrase **Complete the fields**.

For example:

```markdown
1. In the top bar, select {{</* ui text="Search or go to" */>}} and find your project.
1. In the left sidebar, select {{</* ui text="Settings" */>}} > {{</* ui text="Repository" */>}}.
1. Expand {{</* ui text="PushRule|Push rules" */>}}.
1. Complete the fields.
```

If you are documenting multiple fields and only one field needs explanation, do it in the same step:

```markdown
1. Expand {{</* ui text="PushRule|Push rules" */>}}.
1. Complete the fields. {{</* ui text="PushRules|Branch name" */>}} must be a regular expression.
```

To describe multiple fields, use unordered list items:

```markdown
1. Select {{</* ui text="PipelineSchedules|New schedule" */>}}.
1. Complete the fields.
   - {{</* ui text="PipelineSchedules|Interval Pattern" */>}}: Select one of the preconfigured
     intervals, or enter a custom interval.
   - {{</* ui text="Pipeline|Variables" */>}}: Add any number of CI/CD variables to the schedule.
```
