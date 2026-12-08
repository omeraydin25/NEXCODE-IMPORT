# frozen_string_literal: true

class TermAgreement < ApplicationRecord
  belongs_to :term, class_name: 'ApplicationSetting::Term'
  belongs_to :user

  scope :accepted, -> { where(accepted: true) }

  validates :user, :term, presence: true

  before_create :set_term_uuid

  private

  def set_term_uuid
    self.term_uuid = term.uuid
  end
end
