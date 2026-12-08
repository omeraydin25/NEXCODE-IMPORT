# frozen_string_literal: true

FactoryBot.define do
  factory :board_label do
    association :board
    label { association(:label, **{ project: board.project }.compact) }
  end
end
