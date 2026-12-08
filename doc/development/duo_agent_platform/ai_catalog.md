---
stage: Agent Foundations
group: AI Catalog
info: Any user with at least the Maintainer role can merge updates to this content. For details, see <https://docs.gitlab.com/development/development_processes/#development-guidelines-review>.
title: AI Catalog backend development guidelines
---

These rules apply to any backend code that reads, creates, or authorizes AI Catalog items and item consumers
(`Ai::Catalog::Item`, `Ai::Catalog::ItemVersion`, and `Ai::Catalog::ItemConsumer`), wherever the code lives.

## Check where an item is used

A user who can read an item can't necessarily use the item in every project or group.
Before code uses an item in a project or group, check that the item is allowed there.
Three things decide that:

- The [item visibility](../../user/duo_agent_platform/ai_catalog.md#item-visibility):
  - `public` items can be used in any project or group.
  - `private` items can be used only in the project that manages the item.
  - `restricted` items can be used only in the top-level group of the project that manages the item.
- The [group hierarchy confinement setting](../../user/duo_agent_platform/ai_catalog.md#confine-the-ai-catalog-to-a-group-hierarchy).
  When a top-level group turns on the setting, its projects can't use items managed outside the hierarchy.
  The setting also blocks items that a project turned on before the setting changed.
  Foundational items are always public, and confinement does not apply to them.
- The item type settings: `duo_custom_agents_enabled`, `duo_custom_flows_enabled`, and `duo_external_agents_enabled`.
  The instance or a top-level group can turn off custom agents, custom flows, or external agents for the whole hierarchy.
  Read the settings from the top-level group where the item is used, not the one that manages the item.

Permission checks don't cover any of these rules.
Permissions on an item, such as `read_ai_catalog_item`, check only the user.
`execute_ai_catalog_item` on a project or group isn't specific to any item.

### Look up the item consumer

An item consumer is the record that turns an item on in a project or group.
Most item types are turned on through a consumer.
Foundational chat agents are the exception: settings turn them on, and they have no consumer.
The `enabled` column on the consumer is not used, and every consumer is created with `enabled: true`.
Do not rely on it to turn an item off.
For the proposal to remove the column, see [issue 644420](https://gitlab.com/gitlab-org/gitlab/-/work_items/644420).
Find the consumer for the project where the item is used.
Then check `execute_ai_catalog_item` on the authorization subject of the consumer, not on the consumer itself:

```ruby
consumer = Ai::Catalog::ItemConsumersFinder
  .new(current_user, params: { project_id: project.id, item_id: item.id })
  .execute
  .first
return unless consumer

Ability.allowed?(current_user, :execute_ai_catalog_item, consumer.authorization_subject(project: project))
```

This pattern covers all three rules.
The [finder](https://gitlab.com/gitlab-org/gitlab/-/blob/master/ee/app/finders/ai/catalog/item_consumers_finder.rb)
returns only consumers that are turned on in the project, and leaves out items that confinement or the item type settings block.
A consumer can only be created where the item visibility allows it.

Confinement and the item type settings can change after a consumer is created.
An item can't reduce its visibility while consumers would fall outside it.
A project transfer can still leave a consumer outside the top-level group of a restricted item.
When the item runs,
[`Ai::Catalog::ItemConsumerPolicy`](https://gitlab.com/gitlab-org/gitlab/-/blob/master/ee/app/policies/ai/catalog/item_consumer_policy.rb)
checks restricted visibility, confinement,
and the item type settings again, along with the foundational flow settings and the pinned version.
For an example of the lookup, see
[`API::Ai::DuoWorkflows::Workflows#find_catalog_consumer_for_workflow!`](https://gitlab.com/gitlab-org/gitlab/-/blob/master/ee/lib/api/ai/duo_workflows/workflows.rb),
which looks up the consumer when a session resumes.
A workflow stores its item and version, not its consumer, so the method finds the consumer for the project of the workflow.
For the policy check, see
[`Ai::Catalog::Flows::ExecuteService#allowed?`](https://gitlab.com/gitlab-org/gitlab/-/blob/master/ee/app/services/ai/catalog/flows/execute_service.rb).

Check where an item is used each time the item runs, not only when the item is saved or turned on.
Repeat the checks when a session resumes, and for the items that another item references.
An item stores its references when the item is saved.

When a request includes an item consumer ID, look up the consumer through the same finder.
The finder then returns the consumer only when the consumer belongs to the project, directly or through inheritance:

```ruby
consumer = Ai::Catalog::ItemConsumersFinder
  .new(current_user, params: { project_id: project.id })
  .execute
  .find_by(id: consumer_id)
```

Do not look up the consumer with `ItemConsumer.find` and authorize the result.
`ItemConsumerPolicy` checks a consumer against its own project or group, not against the project in the request.

To get the version that a consumer runs, call `consumer.pinned_version`.
Despite its name, `pinned_version_prefix` holds an exact version, such as `1.2.0`.
When the value is `nil`, the consumer runs the latest version of the item.
When a version comes from user input, call `item.resolve_version(value, track_missing: false)` and handle `nil`.
Without `track_missing: false`, a version that is not found raises an error in development and test.

Projects in a personal namespace have no consumers, because
[`Ai::Catalog::ItemConsumers::CreateService`](https://gitlab.com/gitlab-org/gitlab/-/blob/master/ee/app/services/ai/catalog/item_consumers/create_service.rb)
rejects consumers for projects that don't belong to a group.

### Handle items without a consumer

An item that another item references, such as an agent that a flow references, has no consumer of its own.
The referenced item doesn't need to be turned on in the project.
Only the item that references it needs a consumer.

Check the referenced item against the project where the referencing item runs:

```ruby
root_ancestor = project.root_ancestor

return false if item.deleted? || !Ability.allowed?(current_user, :read_ai_catalog_item, item)
return false if item.blocked_by_namespace_restriction?(project)
return false if item.outside_restricted_hierarchy?(project)
return false if item.visibility_private? && item.project_id != project.id
return false if item.custom_agent? && !root_ancestor.duo_custom_agents_enabled
return false if item.custom_flow? && !root_ancestor.duo_custom_flows_enabled
return false if item.third_party_flow? && !root_ancestor.duo_external_agents_enabled
```

For the agents that a flow references,
[`Ai::Catalog::Flows::ReferenceChecks`](https://gitlab.com/gitlab-org/gitlab/-/blob/master/ee/app/services/ai/catalog/flows/reference_checks.rb)
runs every check except the item type settings.
It also adds rules for flows, such as requiring the agent to be at least as visible as the flow.
[`Ai::Catalog::ResolveWorkflowItemsService#sub_item`](https://gitlab.com/gitlab-org/gitlab/-/blob/master/ee/app/services/ai/catalog/resolve_workflow_items_service.rb)
adds the custom agents check.

### Leave out hidden items

A hidden item is an item with `deleted_at` set, which `item.deleted?` checks.
Deleting an item hides it instead when any consumer or flow reference remains,
including the parent consumer on the top-level group.
For the rule, see [`Ai::Catalog::Items::BaseDestroyService`](https://gitlab.com/gitlab-org/gitlab/-/blob/master/ee/app/services/ai/catalog/items/base_destroy_service.rb).

Hidden items keep working where they are already turned on, so the finder still returns their consumers.
`read_ai_catalog_item` still passes for a hidden item.
Code that lists items, turns them on, or adds a new reference to them must leave out hidden items,
with the `Item.not_deleted` scope or `item.deleted?`.

### Preload policy data for lists

The policies read several associations for each consumer and item.
In code that checks a list of them:

- Before you authorize a list of consumers, preload what the policy reads with
  [`Ai::Catalog::Preloaders::ItemConsumerPolicyPreloader`](https://gitlab.com/gitlab-org/gitlab/-/blob/master/ee/app/models/ai/catalog/preloaders/item_consumer_policy_preloader.rb),
  as [`Resolvers::Ai::Catalog::ConfiguredItemsResolver`](https://gitlab.com/gitlab-org/gitlab/-/blob/master/ee/app/graphql/resolvers/ai/catalog/configured_items_resolver.rb) does.
  For a list of items, use
  [`Ai::Catalog::Preloaders::ItemPolicyPreloader`](https://gitlab.com/gitlab-org/gitlab/-/blob/master/ee/app/models/ai/catalog/preloaders/item_policy_preloader.rb).
- When you list the items available in a project, check `read_ai_catalog_item_consumer`, not `execute_ai_catalog_item`.
  For foundational flows, the `foundational_flow_blocked` condition in the execute check can make a request to the AI gateway,
  and the read check does not.

## Choose between direct and inherited item consumers

An item consumer has one of two
[kinds](https://gitlab.com/gitlab-org/gitlab/-/blob/master/ee/app/models/ai/catalog/item_consumer.rb):

- `direct`: A project consumer turns the item on for that project.
  Each project consumer has a parent `direct` consumer on the top-level group, set in `parent_item_consumer`.
  `ItemConsumers::CreateService` finds or creates the parent.
- `inheritance`: One consumer on a top-level group turns the item on for every project in the hierarchy,
  including projects created later.
  The projects have no consumers of their own.

Do not use `group_id` to check the kind.
A consumer on a top-level group can be either kind, but a group has at most one consumer for each item.
Turning on inheritance for an item replaces the `direct` consumer of the group.

Group inheritance is in development, behind the `ai_catalog_group_inherited_consumers` feature flag.
The feature flag actor is the top-level group.
For more information, see [epic 22487](https://gitlab.com/groups/gitlab-org/-/work_items/22487).

Every caller that finds consumers for a project must decide whether to include inheritance consumers,
and make that choice explicit in the code.
`ItemConsumersFinder` includes inheritance consumers by default when you pass `project_id` and the feature flag is on.
To leave them out, pass `include_inherited: false`.
Do not use
[`configured_ai_catalog_items`](https://gitlab.com/gitlab-org/gitlab/-/blob/master/ee/app/models/ee/project.rb)
on a project to find every item turned on for the project.
The association returns only the records on the project itself, never the inheritance consumer on its top-level group.

Before code updates or deletes a consumer on behalf of one project, check that the consumer belongs to that project
(`consumer.project_id == project.id`).
For a project, the finder can return the inheritance consumer of its top-level group.
[`ItemConsumers::UpdateService`](https://gitlab.com/gitlab-org/gitlab/-/blob/master/ee/app/services/ai/catalog/item_consumers/update_service.rb)
and [`ItemConsumers::DestroyService`](https://gitlab.com/gitlab-org/gitlab/-/blob/master/ee/app/services/ai/catalog/item_consumers/destroy_service.rb)
change whichever consumer you pass them.
A change to an inheritance consumer changes the item for every project in the hierarchy, not only one project.

Foundational flows do not support group inheritance yet, so code for foundational flows needs to check only `direct` consumers.
The [foundational flow sync code](https://gitlab.com/gitlab-org/gitlab/-/blob/master/ee/app/services/ai/catalog/flows/sync_foundational_flows_service.rb)
creates a `direct` consumer for each project, and `ItemConsumers::CreateService` rejects `inheritance` for foundational flows.
For the proposal to move foundational flows to group inheritance, see [issue 627525](https://gitlab.com/gitlab-org/gitlab/-/work_items/627525).

## Read the service account of a consumer

Only flows and external agents have a service account.
The consumer on the top-level group holds it, whether that consumer is the parent `direct` consumer or the inheritance consumer.
`service_account` is always `nil` on a project consumer.
Read the service account with `active_service_account`, which falls back to the parent consumer.

## Authorize item consumers

When code checks `read_ai_catalog_item_consumer` or `execute_ai_catalog_item` on a consumer for a project,
check the permission on the subject that `authorization_subject` returns, not on the consumer itself.

An inheritance consumer belongs to the top-level group, so the consumer policy checks the permissions of the user in that group.
Without the authorization subject, users who are members of the project but not the group are denied.
The authorization subject grants execute when the user has that permission in the project.
It grants read when the user has that permission and is a member of the project.
The subject grants them only when the project is in the hierarchy of the consumer and the feature flag is on.
For a `direct` consumer, the method returns the consumer, so the call is correct for both kinds.

In GraphQL, [`Types::Ai::Catalog::ItemConsumerType`](https://gitlab.com/gitlab-org/gitlab/-/blob/master/ee/app/graphql/types/ai/catalog/item_consumer_type.rb)
builds the authorization subject from the `:ai_catalog_authorizing_project` context value.
A resolver that returns consumers for a project must set it, as `ConfiguredItemsResolver` does:

```ruby
context.scoped_set!(:ai_catalog_authorizing_project, project)
```

Without it, the type authorizes an inheritance consumer against the top-level group.
The type clears the value for nested fields, so nested consumers are not checked against the project.

Changing a consumer works differently.
The authorization subject does not grant `admin_ai_catalog_item_consumer` through the project.
To change or delete an inheritance consumer, a user requires the permission on the top-level group.
The change affects every project in the hierarchy.

## Identify the type of an item

Code for one type of item often doesn't apply to another, so find the type of an item first:

| Type | Stored as | Turned on by | Runs through |
| ---- | --------- | ------------ | ------------ |
| Custom agent | An `ai_catalog_items` row | A consumer | `Ai::Catalog::Agents::BuildFlowConfigService` wraps the version in a flow configuration |
| Custom flow | An `ai_catalog_items` row | A consumer | `Ai::Catalog::Flows::ExecuteService` sends the flow configuration of the version |
| Custom external agent | An `ai_catalog_items` row | A consumer | `Ai::FlowTriggers::RunService` runs a CI/CD workload |
| Foundational chat agent | Code, and on GitLab.com an `ai_catalog_items` row for some agents | Foundational agent settings, with no consumer | The definition in the GitLab Duo Workflow Service, found from `workflow_definition` |
| Foundational flow | Code, and an `ai_catalog_items` row with a placeholder definition | Foundational flow settings, synced into `direct` consumers | Several services start the run, and each creates the workflow through `Ai::DuoWorkflows::CreateWorkflowService`. The GitLab Duo Workflow Service runs its own definition |
| Foundational external agent | An `ai_catalog_items` row | A consumer | The same as a custom external agent |

Check the type with the predicates on the item, such as `custom_agent?`, `custom_flow?`, `foundational_flow?`, and `third_party_flow?`.
External agents use the `third_party_flow` item type, so `third_party_flow?` is true for every external agent.
Do not infer the type from other values.
For example, to check that a workflow runs a custom flow, use `workflow.ai_catalog_item_version&.item&.custom_flow?`.
A workflow that runs a foundational flow also has an item version, and `!item.foundational?` is also true for custom agents and external agents.

Foundational flows are defined in
[`Ai::Catalog::FoundationalFlow`](https://gitlab.com/gitlab-org/gitlab/-/blob/master/ee/app/models/ai/catalog/foundational_flow.rb),
and foundational chat agents in
[`Ai::FoundationalChatAgentsDefinitions`](https://gitlab.com/gitlab-org/gitlab/-/blob/master/ee/lib/ai/foundational_chat_agents_definitions.rb).
For an example of the settings that turn on a foundational chat agent, see
[`Ai::DuoWorkflows::CreateWorkflowService#check_agentic_chat_access`](https://gitlab.com/gitlab-org/gitlab/-/blob/master/ee/app/services/ai/duo_workflows/create_workflow_service.rb).

When code uses a foundational item:

- Do not hardcode the ID of a foundational item.
  The IDs on GitLab.com are not the IDs on other instances.
  `Item#foundational_chat_agent?` and `Item::FOUNDATIONAL_EXTERNAL_AGENT_IDS` work only on GitLab.com.
- Find a foundational flow with the generated accessor for its reference, such as `Ai::Catalog::FoundationalFlow.code_review_v1`.
  The `Gitlab/Ai/AvoidFoundationalFlowStringLookup` cop flags `find_by_reference` with a hardcoded reference.
  To find the items for a reference, use the `Item.with_foundational_flow_reference` scope.
- Read the attributes of a foundational flow from `Item#foundational_flow`, not from the item row.
  The row holds only a name, a description, and a placeholder definition.
  The row is created when foundational flows are synced for a group, not when GitLab is deployed or upgraded.
- Expect a list of items to include foundational chat agents that have no row.
  [`Item.include_foundational_items`](https://gitlab.com/gitlab-org/gitlab/-/blob/master/ee/app/models/ai/catalog/item.rb)
  adds them to the query with a `nil` ID and a `reference`.
- Expect a list of consumers to include consumers for foundational chat agents that are not stored.
  On GitLab.com, `ItemConsumersFinder` with `include_foundational_consumers: true` builds them in memory with negative IDs.
  Do not reload or update them, or look them up by ID.

Foundational items are moving from `ai_catalog_items` rows to definitions in code, starting with foundational chat agents.
For more information, see [epic 21954](https://gitlab.com/groups/gitlab-org/-/work_items/21954)
and [issue 639997](https://gitlab.com/gitlab-org/gitlab/-/work_items/639997).

## Validate item versions

The GitLab Duo Workflow Service validates the definitions of custom agent and custom flow versions.
Other item types do not need this validation.
The create and update services for agents and flows run the validation, then set `dws_flow_config_validated` on the version.
Do not set `dws_flow_config_validated` yourself, except for a definition that was already validated or that GitLab generates, as `ItemVersions::RestoreService` and `WrappedAgentFlowBuilder` do.
Otherwise, the version saves a definition that the GitLab Duo Workflow Service did not check, and the item can fail when it runs.

## Log with the AI Catalog logger

For code in the AI Catalog feature category (`feature_category: :ai_catalog_curation`), log with
[`Ai::Catalog::Logger`](https://gitlab.com/gitlab-org/gitlab/-/blob/master/ee/lib/ai/catalog/logger.rb).
Include [`Ai::Catalog::Loggable`](https://gitlab.com/gitlab-org/gitlab/-/blob/master/ee/lib/ai/catalog/loggable.rb)
and call `ai_catalog_logger` instead of building a logger yourself.

Pass the consumer, item, or version to `context` instead of logging their attributes yourself.
The logger adds an allowed list of their attributes to each entry.
When you pass a consumer, the logger also logs the item and pinned version of the consumer.
The log methods take `message:` as a keyword argument:

```ruby
ai_catalog_logger.context(consumer: item_consumer)
ai_catalog_logger.error(message: 'Flow execution failed', error_message: response.message)
```

## Related topics

- [Turn custom agents on or off](../../user/duo_agent_platform/agents/custom.md#turn-custom-agents-on-or-off)
- [Turn custom flows on or off](../../user/duo_agent_platform/flows/custom.md#turn-custom-flows-on-or-off)
- [Turn external agents on or off](../../user/duo_agent_platform/agents/external.md#turn-external-agents-on-or-off)
