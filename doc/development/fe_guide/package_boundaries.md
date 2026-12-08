---
stage: none
group: unassigned
info: Any user with at least the Maintainer role can merge updates to this content. For details, see <https://docs.gitlab.com/development/development_processes/#development-guidelines-review>.
title: Frontend package boundaries
---

Every top-level folder under `app/assets/javascripts` is a package. `config/dependency_cruiser.mjs`
enforces which packages may import which, so that shared code stays reusable and features stay
separable.

A package spans both editions. `app/assets/javascripts/ci/` and `ee/app/assets/javascripts/ci/` are
the same package, so EE code that imports its CE counterpart is internal to the package and allowed.

`config/frontend_packages.mjs` defines three kinds of packages.

| Kind | Members | May import | May be imported by |
| ---- | ------- | ---------- | ------------------ |
| Shared layer | The `SHARED_LAYER` list, such as `vue_shared`, `lib`, and `graphql_shared` | Other shared-layer packages only | Anything |
| Feature | Every other folder, such as `ci`, `boards`, and `work_items` | Shared-layer packages and other features | Features and entrypoints |
| Entrypoint | The `ENTRYPOINTS` list: `pages` and `entrypoints` | Anything | Nothing |

## Rules

Two rules enforce the table above. Both run in CI through `scripts/static-analysis`, and on
`git push` through the `dependency-rules` hook in `lefthook.yml`.

`no-shared-layer-imports-from-features` stops a shared-layer package from importing feature code. A
shared-layer module can be imported from anywhere, so when it reaches into a feature, every consumer
of that module depends on that feature as well. The shared module then cannot be reused without the
feature, and neither can be extracted.

`no-imports-from-entrypoints` stops anything from importing an entrypoint. The `pages` folder
mirrors the Rails controller and action tree, and `entrypoints` holds webpack entry files. Both
exist to wire other packages together, so nothing depends on them.

## Fix a violation

To fix `no-shared-layer-imports-from-features`, move the value the shared module needs into the
shared layer, or move the module out of the shared layer and into the feature it belongs to. Prefer
the second option when the module is only used by one feature.

Check what the value means before you move it. A string that appears in two packages is not
necessarily the same concept, and merging two unrelated concepts into one shared constant couples
the packages that use them.

To fix `no-imports-from-entrypoints`, move the shared code out of `pages` into a package, then
import it from both the entrypoint and the other consumer.

## Baselines

Violations that already existed when a rule was introduced are listed in
`.dependency_cruiser_todo/`, one file per rule. Each entry names a single file, so the rules fail
only on new violations.

To see the real violation count, ignore the baselines. No CI job reports this number, so run it
yourself when you want it:

```shell
REVEAL_DEPS_TODO=1 yarn deps:check:all
```

After you fix violations, regenerate the affected list so the count goes down:

```shell
node scripts/frontend/generate_dependency_cruiser_todo.mjs no-shared-layer-imports-from-features
```

Run the script without an argument to regenerate every list. The script reads the rules from
`config/dependency_cruiser.mjs`, so a baseline cannot drift from the rule CI enforces.

## Move code out of the monolith

Some code is needed outside the monolith, by a micro-frontend, a LabBench module, or a
package in [`gitlab-org/frontend/toolkit`](https://gitlab.com/gitlab-org/frontend/toolkit). Use
this chart to decide whether that code moves to an npm package or stays in the monolith. The
decisions behind it are in the
[micro-frontend platform design document](https://handbook.gitlab.com/handbook/engineering/architecture/design-documents/mfe_platform/).

```mermaid
flowchart TB
    accTitle: Package or monolith decision chart
    accDescr: Decides whether frontend code is deleted, becomes a micro-frontend, stays in the monolith, joins an existing package, or needs a new package request.
    start([Code to share]) --> used{Is it used?}
    used -- No --> del[Delete it]
    used -- Yes --> surface{Is it a product<br/>surface that<br/>deploys on<br/>its own?}
    surface -- Yes --> mfe[MFE application,<br/>not a package]
    surface -- No --> coupled{Does it import<br/>feature code,<br/>ee_else_ce, or<br/>HAML data?}
    coupled -- Yes --> agnostic{Can it become<br/>feature- and<br/>edition-agnostic?}
    agnostic -- No --> feature[Stays in the<br/>feature that<br/>owns it]
    agnostic -- Yes,<br/>refactor first --> start
    coupled -- No --> consumer{Does a consumer<br/>outside the<br/>monolith exist<br/>or is one<br/>planned?}
    consumer -- No --> shared[Stays in the<br/>shared layer]
    consumer -- Yes --> existing{Does an<br/>existing<br/>package fit?}
    existing -- Generic UI --> ui["@gitlab/ui"]
    existing -- Pure<br/>function --> utils["@gitlab/<br/>frontend-utils"]
    existing -- Test<br/>plumbing --> tests["@gitlab/<br/>frontend-tests"]
    existing -- Config<br/>or CI --> config["@gitlab/<br/>frontend-config"]
    existing -- None --> together{Does it<br/>change together<br/>with another<br/>package?}
    together -- Yes --> fold[Add it to<br/>that package]
    together -- No --> ready{Stable API,<br/>named<br/>maintainers, and<br/>a six-month plan?}
    ready -- No --> shared
    ready -- Yes --> request[New package<br/>request]
```

Delete unused code before you look for a new home for it.

An npm package is built into the monolith and released with it. If a product surface must deploy
on its own, make it a micro-frontend application instead.

A package cannot use feature code, `ee_else_ce`, or data that HAML injects. If the code needs
them, first refactor it so that the monolith passes them in, for example through props or slots.
This can be a large refactor.

Keep the code in the monolith unless a consumer outside the monolith exists today or is planned.

If an existing package fits, contribute to it instead of creating a new one. The chart does not
cover GitLab-specific UI components yet. The Design System group still has to decide whether they
go in `@gitlab/ui` or a new package. Ask in `#g-ui_platform` before you request a package for one.

Code that changes with another package in most merge requests belongs in that package. Code that
changes on its own and has a stable API is a standalone package.

To request a new package, open a `New package request` work item in
`gitlab-org/frontend/toolkit`. The request lists the maintainers, the consumers, and the plan for
the next six months. For the steps, see the
[toolkit group page](https://gitlab.com/gitlab-org/frontend/toolkit).

## Check your changes

`yarn deps:check` accepts files or folders:

```shell
yarn deps:check app/assets/javascripts/vue_shared
```
