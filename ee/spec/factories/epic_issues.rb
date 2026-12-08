# frozen_string_literal: true

FactoryBot.define do
  factory :epic_issue, traits: [:with_parent_link] do
    transient do
      epic { nil }
      issue { nil }
      resolved_epic do
        if epic.present?
          epic
        elsif issue.present?
          association(:epic, group: issue.project.group, strategy: :create)
        else
          association(:epic, strategy: :create)
        end
      end
      resolved_issue do
        issue.presence || association(
          :issue,
          project: association(:project, group: resolved_epic.group, strategy: :create),
          strategy: :create
        )
      end
    end

    relative_position { RelativePositioning::START_POSITION }

    trait :with_parent_link do
      work_item_parent_link do
        association(
          :parent_link,
          work_item_id: resolved_issue.id,
          relative_position: relative_position,
          work_item_parent: resolved_epic.work_item
        )
      end
    end

    after(:build) do |epic_issue, evaluator|
      epic_issue.epic = evaluator.resolved_epic
      epic_issue.issue = evaluator.resolved_issue

      # Update parent link relationships
      epic_issue.work_item_parent_link.work_item_parent = epic_issue.epic.work_item
      if epic_issue.issue.persisted?
        epic_issue.work_item_parent_link.work_item = WorkItem.find(epic_issue.issue.id)
      else
        work_item = WorkItem.new(epic_issue.issue.attributes)
        epic_issue.work_item_parent_link.work_item = work_item
      end
    end
  end
end
