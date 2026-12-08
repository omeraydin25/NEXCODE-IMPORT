<!-- Use this template to propose any change to the left sidebar navigation. Read https://handbook.gitlab.com/handbook/product/ux/navigation/ first. Proposals missing the problem or an alternative stay in Nav request::Start until they're complete. Add your own group:: label so the proposal routes to your team. Design Strategy reviews it, but the work belongs to the requesting team. -->

## What's changing

<!-- One or two sentences. Include the proposed label for a new or renamed item: one or two words. Ask the technical writer for your stage group to review it. -->

| Item | Context (project, group, Your work, Admin area) | Current location and level | Proposed location and level |
| --- | --- | --- | --- |
|  |  |  |  |

## Type of request

<!-- Check the one that best fits. Design Strategy confirms it during review. -->

- [ ] **Placement:** a destination users return to, placed at sub-level next to related items, or a rename, removal, or reorder that brings consistency.
- [ ] **Prominence:** a top-level addition, an item enabled by default, an item moved up the sort order, or a promotional treatment such as a badge or hotspot.
- [ ] **Structural:** a change to how the navigation works, a new pattern, or a change to a region of the sidebar.

## The user's job

<!-- Which job does this support (https://handbook.gitlab.com/handbook/product/ux/jobs-to-be-done/), who does it, and how often? Where would someone doing that job look for this, and why is this the right place? -->

## Business case

<!-- The problem the business has and the outcome you expect. Adoption or usage goals on their own do not qualify. -->

## Alternatives considered

<!-- At least one alternative outside the navigation, such as an empty state, a page-level entry point, or a contextual link (https://design.gitlab.com/patterns/feature-discovery/). Say why it isn't enough. -->

## For prominence requests

<!-- Prominence is earned. Link the in-context entry points that already shipped, and show evidence that users go looking for this in the navigation, such as search queries, direct URL visits, docs traffic, or support questions. Clicks on an in-context entry point show people found it there, not that they need it in the navigation. -->

## UX review and counterpart support

<!-- Link the UX review with your stage group's design DRI. Mention your product, design, and research counterparts to confirm their support. Research support is needed on the full validation path only. -->

## Rollout

<!-- Note any feature flag, whether the item will live in two places during rollout and for how long, and how users will learn about the change (https://design.gitlab.com/patterns/navigation-sidebar/#communicating-changes-to-users). -->

---

## Review

**Design Strategy** confirms the request type, moves the issue to `~"Nav request::In review"`, and shares feedback within two weeks.

Placement requests that follow existing patterns take the [limited validation path](https://handbook.gitlab.com/handbook/product/ux/navigation/#limited-validation-path), and either Valerie Karnes (`@valeriek`) or Emily Sybrant (`@esybrant`) can approve. Prominence and structural requests take the [full validation path](https://handbook.gitlab.com/handbook/product/ux/navigation/#full-validation-path), including research, and both approve. Design Strategy brings in Design System for structural requests. If the approvers disagree, the Chief Design Officer decides. To dispute a decision, follow the [reconciliation process](https://handbook.gitlab.com/handbook/product/ux/navigation/#reconciliation-process).

| Decision record | |
| --- | --- |
| Request type and path |  |
| Decision |  |
| Decided by and date |  |
| Rationale |  |

### After approval

- [ ] Implement using the [navigation sidebar development guidelines](https://docs.gitlab.com/development/navigation_sidebar/), including Snowplow tracking.
- [ ] Describe the change in the release notes.
- [ ] Put user communication in place before the change reaches users.
- [ ] Set a removal date for any interim duplicate location.

<!-- Nav request:: labels: Start → In review → Problem validation or Solution validation → Approved or Rejected. Design Strategy moves the label during review. Approvers set the final label. -->

/label ~UX ~"UI text" ~navigation ~"Design Strategy" ~"type::ignore" ~"Nav request::Start"