# frozen_string_literal: true

class ServiceHook < WebHook
  include Presentable

  extend ::Gitlab::Utils::Override

  self.allow_legacy_sti_class = true

  has_many :web_hook_logs, foreign_key: 'web_hook_id', inverse_of: :web_hook

  belongs_to :integration
  validates :integration, presence: true

  def execute(data, hook_name = 'service_hook', idempotency_key: nil)
    super
  end

  override :parent
  delegate :parent, to: :integration
end
