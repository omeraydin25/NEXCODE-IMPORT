# frozen_string_literal: true

class PmApplicationRecord < ApplicationRecord # rubocop:disable Gitlab/BoundedContexts, Gitlab/NamespacedClass -- base class for the pm connection, like SecApplicationRecord
  self.abstract_class = true

  connects_to database: { writing: :pm, reading: :pm } if Gitlab::Database.has_config?(:pm)
end
