# frozen_string_literal: true

class Dast::ProfileSchedule < ::SecApplicationRecord
  include CronSchedulable
  include Limitable

  CRON_DEFAULT = '* * * * *'

  self.table_name = 'dast_profile_schedules'

  self.limit_name = table_name
  self.limit_scope = :project
  self.limit_relation = :with_active_schedules

  belongs_to :project
  belongs_to :dast_profile, class_name: 'Dast::Profile', optional: false, inverse_of: :dast_profile_schedule
  belongs_to :owner, class_name: 'User', optional: true, foreign_key: :user_id

  validates :timezone, presence: true
  validate :timezone_is_valid_iana, if: :timezone?
  validates :starts_at, presence: true
  validates :dast_profile_id, uniqueness: true

  attribute :cadence, ::Gitlab::Database::Type::IndifferentJsonb.new
  validates :cadence, json_schema: { filename: 'dast_profile_schedule_cadence' }

  validate :validate_plan_limit_not_exceeded_while_activating, if: :will_save_change_to_active?

  scope :with_project, -> { includes(:project) }
  scope :with_profile, -> { includes(dast_profile: [:dast_site_profile, :dast_scanner_profile]) }
  scope :with_owner, -> { includes(:owner) }
  scope :active_for_project, ->(project_id) { where(project_id: project_id).active }
  scope :active, -> { where(active: true) }

  before_save :set_cron, :set_next_run_at

  def repeat?
    cadence.present?
  end

  def schedule_next_run!
    return deactivate! unless repeat?

    super
  end

  def audit_details
    owner&.name
  end

  def with_active_schedules
    self.class.active_for_project(project_id)
  end

  def owner_valid?
    Ability.allowed?(owner, :create_on_demand_dast_scan, project)
  end

  def deactivate!
    update!(active: false)
  end

  private

  def cron_timezone
    Time.zone.name
  end

  def set_cron
    self.cron =
      if repeat?
        Gitlab::Ci::CronParser.parse_natural_with_timestamp(starts_at, cadence)
      else
        CRON_DEFAULT
      end
  end

  def set_next_run_at
    return super unless will_save_change_to_starts_at?

    self.next_run_at = cron_worker_next_run_from(starts_at)
  end

  def worker_cron_expression
    Gitlab::SidekiqConfig.cron_jobs['app_sec_dast_profile_schedule_worker']['cron']
  end

  # @note Accepts any IANA identifier, not only those in ActiveSupport::TimeZone.all, so that
  #   existing rows survive tzdata renames (for example Europe/Kiev to Europe/Kyiv in Rails 8.1).
  def timezone_is_valid_iana
    TZInfo::Timezone.get(timezone)
  rescue TZInfo::InvalidTimezoneIdentifier
    errors.add(:timezone, :inclusion, value: timezone)
  end

  # Plan limit is checked on: :create and if: :will_save_change_to_active?
  # The will_save_change_to_active? returns false when the new object is created
  # with the same value as the db defaults. That's why we need to this indirect to call validate_plan_limit_not_exceeded.
  def validate_plan_limit_not_exceeded_while_activating
    return if active == false

    validate_plan_limit_not_exceeded
  end
end
