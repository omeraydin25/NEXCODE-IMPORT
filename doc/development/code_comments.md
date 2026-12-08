---
stage: none
group: unassigned
info: Any user with at least the Maintainer role can merge updates to this content. For details, see <https://docs.gitlab.com/development/development_processes/#development-guidelines-review>.
title: Code comments
---

## Core principles

Self-explanatory coding and avoiding additional comments should be the first goal.
It can be strengthened by using descriptive method naming, leveraging Ruby's expressiveness,
using keyword arguments, creating small and single-purpose methods, following idiomatic conventions, using enums, etc.

If the code isn't self-explanatory enough,
comments can play a crucial role in providing context and rationale that cannot be expressed through code alone.

Code comments are as much part of the code as the code itself.
They should be maintained, updated, and refined as the code evolves or as our understanding of the system increases.

Key principles to follow:

- Comments should stay as close as possible to the code they're referencing
- Comments should be short and avoid redundancy
- Assume the next person reading this code has no context and limited time to understand it

## Code comments should focus more on the "why" and not the "what" or "how"

The code itself should clearly express what it does.
Explaining functionality within comments creates an additional maintenance burden,
as they can become outdated when code changes, potentially leading to confusion.
Instead, comments should explain why certain decisions were made or why specific approaches were taken.

For example:

- Working around system limitations
- Implementing complex business logic that requires deep domain knowledge
- Handling legacy system constraints

Example of a good comment:

```ruby
def fetch_issues
  # The external API ignores page sizes above 100.
  client.issues(per_page: 100)
end
```

Example of an unnecessary comment:

```ruby
# Calculate the total amount
def calculate_total(items)
  # Implementation
end
```

### Higher level code comments and class/module level documentation

The GitLab codebase has many libraries which are re-used in many places.
Some of these libraries (for example, [`ExclusiveLeaseHelpers`](https://gitlab.com/gitlab-org/gitlab/-/blob/d1d70895986065115414f6463fb82aa931c26858/lib/gitlab/exclusive_lease_helpers.rb#L5))
have complicated internal implementations which are time-consuming to read through and understand the implications of using the library.
Similarly, some of these libraries have multiple options which have important outcomes
that are difficult to understand by simply reading the name of the parameter.

We don't have hard guidelines for whether or not these libraries should be documented in separate developer-facing Markdown files
or as comments above classes and modules, and we see a mix of these approaches throughout the GitLab codebase.
In either case, we believe the value of the documentation increases with how widely the library is used and decreases
with the frequency of change to the implementation and interface of the library.

When you document a Ruby library's options, put them in one of these places:

- A Markdown page
- The comment above the class or module
- A `@note` tag

Do not use `@param` or `@option` tags for them, except in the code listed under class and method documentation.

## Keep comments short

Limit a comment to three lines of prose.
Put longer rationale in the merge request description or the issue, which readers can find through `git blame`.

The `Gitlab/CommentLength` RuboCop cop enforces this limit. It doesn't count:

- YARD tag lines, such as `@note`, `@see`, `@todo`, and `@!attribute`
- YARD `@example` tags and the indented code below them
- Blank lines, magic comments, RuboCop directives, and `# noinspection` comments
- The comment directly above a class or module

A tag description that wraps onto indented lines counts those lines as prose.

## Comments for follow-up actions

Whenever you add comments to the code that are expected to be addressed
in the future, create a technical debt issue. Then put a link to it
to the code comment you've created. This allows other developers to quickly
check if a comment is still relevant and what needs to be done to address it.

Above a Ruby method or scope, use a YARD `@todo` tag with the issue URL instead of a `# TODO:` comment:

```ruby
# @todo Remove after code_owner is migrated to rule_type: https://gitlab.com/gitlab-org/gitlab/-/issues/11834
scope :code_owner, -> { where(code_owner: true).or(where(rule_type: :code_owner)) }
```

## Class and method documentation

In Go, give each top-level exported name outside `_test.go` files a doc comment, as [Go Code Review Comments](https://github.com/golang/go/wiki/CodeReviewComments#doc-comments) describes.
In JavaScript, follow the [type hinting](fe_guide/type_hinting.md) guidelines.

Do not document the parameters and return values of Ruby methods with YARD `@param`, `@option`, and `@return` tags.
When you change a Ruby method that has these tags, remove them.
If a tag explains something the name doesn't, such as a library option, move the explanation to one of these places:

- A Markdown page
- The comment above the class or module
- A `@note` tag

Keep the tags in this code:

- Lookbook previews in `spec/components/previews/`, where Lookbook builds preview controls from `@param`
- Code that uses YARD types for RubyMine type checks: the [`remote_development`](https://gitlab.com/gitlab-org/gitlab/-/tree/master/ee/lib/remote_development#type-safety) domain, `lib/gitlab/fp/`, and `tooling/ai_harness/`
- Vendored gems in `vendor/`, which keep their upstream documentation

Do not add a prose description above a Ruby method.
If the name and signature don't say what the method does, rename the method.

When a comment above a Ruby method explains why the method works the way it does, write it as [YARD](https://yardoc.org/) tags:

- Put the why in a `@note` tag.
- Put a follow-up in a `@todo` tag with the issue URL.
- Link to related code or documentation with a `@see` tag.
  Refer to other methods or classes with a linkable reference, for example `{#find_payment}`.

The `Gitlab/MethodCommentYardOnly` RuboCop cop flags prose above a method.

Example:

```ruby
# @note Reads from the primary database, because a replica can lag behind the payment write.
# @see https://docs.gitlab.com/development/database/load_balancing/
def find_payment(id)
  # ...
end
```

## Comments in tests

Tests rarely need comments.
Test names say what a test checks: RSpec `describe`, `context`, and `it` descriptions, Go `t.Run` names, and Jest `describe` and `it` descriptions.

Cover an edge case in the code's own behavior with a test that has a descriptive name, instead of a code comment.
For example, instead of a comment that says a blank amount is sent as `nil`, add this RSpec example:

```ruby
it 'sends a blank amount as nil' do
  # ...
end
```

When you change a test, remove comments that describe what the test does or checks.
Keep magic comments, linter directives, and follow-up comments with an issue URL.
