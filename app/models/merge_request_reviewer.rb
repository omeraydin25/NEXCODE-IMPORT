# frozen_string_literal: true

class MergeRequestReviewer < ApplicationRecord
  include MergeRequestReviewerState
  include BulkInsertSafe # must be included _last_ i.e. after any other concerns

  belongs_to :merge_request
  belongs_to :reviewer, class_name: 'User', foreign_key: :user_id, inverse_of: :merge_request_reviewers
  belongs_to :project

  scope :not_for_users, ->(user_ids) { where.not(user_id: user_ids) }
  scope :not_in_state, ->(state) { where.not(state: state) }

  def self.update_all_state(state)
    update_all(state: state, updated_at: Time.current)
  end

  def cache_key
    [model_name.cache_key, id, state, reviewer.cache_key]
  end
end
