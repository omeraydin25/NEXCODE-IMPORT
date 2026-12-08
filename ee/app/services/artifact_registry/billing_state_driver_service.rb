# frozen_string_literal: true

module ArtifactRegistry
  # Reconciles the two billing conditions the registry holds for each provisioned namespace, the
  # suspension and the usage-limit block, against the plan behind it and the CustomersDot verdict.
  #
  # A run reconciles both conditions, a lift sweep only lifts limit blocks, and the renewal trigger
  # reconciles only the suspension. Every condition call is idempotent, so a failed or repeated call
  # is retried by the next run rather than handled here.
  class BillingStateDriverService
    include Gitlab::Utils::StrongMemoize

    MODES = %i[run sweep renewal].freeze

    GRACE_PERIOD = 14.days

    ACTIVE_STATUS = 'active'
    LIMIT_BLOCKED_STATUS = 'limit_blocked'
    SUSPENDED_STATUS = 'suspended'
    # A status that outranks a condition hides whether the registry holds it, so the driver applies
    # or lifts the condition anyway.
    STATUSES_MASKING_SUSPENSION = %w[disabled blocked deleted purged].freeze
    STATUSES_MASKING_LIMIT_BLOCK = [SUSPENDED_STATUS, *STATUSES_MASKING_SUSPENSION].freeze
    KNOWN_STATUSES = [ACTIVE_STATUS, LIMIT_BLOCKED_STATUS, *STATUSES_MASKING_LIMIT_BLOCK].freeze

    REGISTRY_LICENSE_PLANS = [::License::PREMIUM_PLAN, ::License::ULTIMATE_PLAN].freeze
    # The GitLab.com plans that map to a registry license, without the free trials.
    REGISTRY_PLANS = (
      ::GitlabSubscriptions::Features::LICENSE_PLANS_TO_SAAS_PLANS.values_at(*REGISTRY_LICENSE_PLANS).flatten -
      ::GitlabSubscriptions::SystemDefined::Plan::FREE_TRIAL_PLANS
    ).freeze

    COUNTERS = %i[unrecognized_status unreadable_plan unusable_billing_anchor unresolved_namespace failed_call].freeze

    # The reasons the resolve-unknown counter labels as themselves. Any other reason from
    # CustomersDot becomes `other`, so a new reason adds no time series per value.
    METRIC_BLOCK_REASONS = (
      UsageLimitResolver::BLOCKING_REASONS + UsageLimitResolver::NAMESPACE_VERDICT_REASONS +
      UsageLimitResolver::LICENSE_VERDICT_REASONS + %w[resolution_error]
    ).freeze
    private_constant :METRIC_BLOCK_REASONS

    # payer is the anchor's group on GitLab.com, and nil elsewhere, where the instance license is the plan.
    Entry = Struct.new(:mapping, :namespace, :payer, :anchor_usable, keyword_init: true)

    # @param mode [Symbol] one of MODES
    # @param mappings [ActiveRecord::Relation<ArtifactRegistry::NamespaceMapping>]
    def initialize(mode:, mappings: NamespaceMapping.all)
      raise ArgumentError, "unknown mode: #{mode.inspect}" unless MODES.include?(mode)

      @mode = mode
      @mappings = mappings
      @counts = COUNTERS.index_with(0)
      @alerting_faults = 0
    end

    # @return [ServiceResponse]
    def execute
      case mode
      when :run then run
      when :sweep then sweep
      when :renewal then renewal
      end

      ServiceResponse.success(payload: { counts: counts })
    end

    private

    attr_reader :mode, :mappings, :counts

    # @note Every suspension call goes out before the first resolve call, so a slow CustomersDot
    #   never delays a suspension.
    def run
      entries = []

      each_mapping do |mapping|
        entry = read_entry(mapping)
        next unless entry

        reconcile_suspension(entry) if driver_enabled?(mapping)
        entries << entry
      end

      entries.each { |entry| reconcile_limit_block(entry) }

      run_counter.increment(faulted: (@alerting_faults > 0).to_s)
    end

    def sweep
      return unless gitlab_com? || connected_instance?

      each_mapping do |mapping|
        # The run lifts a flag-off block on its own, so the sweep skips it.
        next unless limit_block_enabled?(mapping)

        namespace = read_namespace(mapping)
        next unless namespace && namespace.status == LIMIT_BLOCKED_STATUS

        reconcile_limit_block(build_entry(mapping, namespace))
      end
    end

    # @note With the driver flag off for an organization, its suspensions hold, even after a
    #   renewal, until the flag is back on and the next run reconciles them.
    def renewal
      each_mapping do |mapping|
        next unless driver_enabled?(mapping)

        entry = read_entry(mapping)
        reconcile_suspension(entry) if entry
      end
    end

    def each_mapping(&block)
      mappings.find_each(&block) # rubocop:disable CodeReuse/ActiveRecord -- false positive, the block-pass is parsed as an argument
    end

    def read_entry(mapping)
      namespace = read_namespace(mapping)
      build_entry(mapping, namespace) if namespace
    end

    # @note A live read: the render path's cache is for display, and acting on it would act on a
    #   stale status.
    def read_namespace(mapping)
      namespace = client.namespace(uuid: mapping.ar_namespace_id)
      return namespace if namespace

      # A 404 during a rolling deploy does not prove the namespace is gone, so the row stays.
      counts[:unresolved_namespace] += 1
      logger.warn(log_data(mapping, message: 'billing state driver: namespace does not resolve'))
      nil
    rescue Client::Error => e
      record_failure(mapping, :namespace, e)
      nil
    end

    def build_entry(mapping, namespace)
      counts[:unrecognized_status] += 1 unless KNOWN_STATUSES.include?(namespace.status)

      usable, payer = resolve_anchor(namespace)
      counts[:unusable_billing_anchor] += 1 unless usable

      Entry.new(mapping: mapping, namespace: namespace, payer: payer, anchor_usable: usable)
    end

    # @note The registry's row is the authority on the payer, so the driver never re-derives it here.
    def resolve_anchor(namespace)
      return [false, nil] unless namespace.billing_entity_type == Client::BILLING_ENTITY_TYPE_TOP_LEVEL_GROUP
      return [false, nil] unless namespace.billing_entity_id

      # Outside GitLab.com every namespace is on the instance license, so the group need not exist.
      return [true, nil] unless gitlab_com?

      group = ::Group.find_by_id(namespace.billing_entity_id)
      group&.root? ? [true, group] : [false, nil]
    end

    def reconcile_suspension(entry)
      return unless entry.anchor_usable

      lapse_date = entry.payer ? group_lapse_date(entry.payer) : instance_lapse_date
      if lapse_date == :unreadable
        counts[:unreadable_plan] += 1
        return
      end

      sync_suspension_date(entry, lapse_date)
      status = entry.namespace.status

      # The unsuspend arm names the statuses it acts on, so an unrecognized one never lifts a suspension.
      if due_for_suspension?(entry, lapse_date)
        condition_call(entry, :suspend) unless status == SUSPENDED_STATUS
      elsif status == SUSPENDED_STATUS || STATUSES_MASKING_SUSPENSION.include?(status)
        condition_call(entry, :unsuspend)
      end
    end

    # @note The stored date is cleared while the plan includes the registry, and set once on the first lapse.
    def sync_suspension_date(entry, lapse_date)
      mapping = entry.mapping

      if lapse_date.nil?
        mapping.update_column(:suspension_date, nil) if mapping.suspension_date
      elsif mapping.suspension_date.nil?
        mapping.update_column(:suspension_date, suspension_date_for(entry, lapse_date))
      end
    end

    def due_for_suspension?(entry, lapse_date)
      return false if lapse_date.nil?
      return false if entry.mapping.suspension_date > today

      entry.payer.present? || instance_grace_period_over?
    end

    # @return [Date, nil, :unreadable] the lapse date, nil while the plan includes the registry
    def group_lapse_date(group)
      subscription = group.actual_gitlab_subscription
      return :unreadable unless subscription

      if REGISTRY_PLANS.include?(subscription.plan_name)
        end_date = subscription.end_date
        return end_date if end_date && end_date < today

        return
      end

      # The history row keeps the previous state of each change, so the last one on a registry plan
      # holds that term's end date and, as its creation time, the day the plan changed.
      last_registry_term = subscription.namespace.gitlab_subscription_histories
        .latest_with_hosted_plan_name_uids(registry_plan_uids)
      return :unreadable unless last_registry_term

      [last_registry_term.end_date, last_registry_term.created_at.utc.to_date].compact.min
    end

    # @note One instance has one license, so the answer holds for every namespace of a run.
    # @return [Date, nil, :unreadable]
    def instance_lapse_date
      license = ::License.current

      if license.nil?
        # A missing license can come from a bad sync, so it starts no grace period.
        :unreadable
      elsif REGISTRY_LICENSE_PLANS.include?(license.plan) && !free_trial_license?(license)
        license.expires_at if license.expired?
      else
        replaced_license_lapse_date(license)
      end
    end
    strong_memoize_attr :instance_lapse_date

    # @note The license whose expiry starts the lapse. A license that replaced it holds a later
    #   expiry, so the grace check reads this license and not the current one.
    # @return [License, nil] nil when the lapse starts on the day the replacing license starts
    def instance_lapse_license
      license = ::License.current

      if license.nil?
        # A missing license starts no grace period, so no license reads the lapse.
        nil
      elsif REGISTRY_LICENSE_PLANS.include?(license.plan) && !free_trial_license?(license)
        license
      else
        replaced_lapse_license(license)
      end
    end
    strong_memoize_attr :instance_lapse_license

    # @note A lower license that replaces one including the registry starts the lapse on the day
    #   it starts. A trial over a paid license keeps the registry until the paid license expires,
    #   so that expiry is the lapse date.
    # @return [Date, :unreadable]
    def replaced_license_lapse_date(license)
      previous = replaced_license(license)
      return :unreadable unless previous

      license.trial? ? previous.expires_at : [previous.expires_at, license.starts_at].compact.min
    end

    # @note The license the current one replaced, the last one that included the registry.
    # @return [License, nil]
    def replaced_license(license)
      ::License.history.find do |candidate|
        candidate.id != license.id && !candidate.trial? && REGISTRY_LICENSE_PLANS.include?(candidate.plan) &&
          candidate.starts_at <= license.starts_at
      end
    end

    # @note The replaced license whose expiry starts the lapse. It is nil when the lapse starts on
    #   the day the replacing license starts.
    # @return [License, nil]
    def replaced_lapse_license(license)
      previous = replaced_license(license)

      previous if previous && instance_lapse_date == previous.expires_at
    end

    # @note A trial license with no paid license under it does not include the registry, the same
    #   test the activation check uses.
    def free_trial_license?(license)
      return false unless license.trial?

      billable_license = ::License.billable_license
      billable_license.nil? || billable_license.trial?
    end

    # @note An expired license suspends only after License::GRACE_PERIOD (License#grace_period_expired?).
    #   The check reads the license whose expiry started the lapse, not the current one. GitLab's
    #   own block, License.block_changes?, reads block_changes_at and can come later or never.
    def instance_grace_period_over?
      license = instance_lapse_license
      return true if license.nil?

      !license.expired? || license.grace_period_expired?
    end

    # @note License#grace_period_expired? turns true the day after expires_at + GRACE_PERIOD.
    def suspension_date_for(entry, lapse_date)
      return lapse_date + GRACE_PERIOD unless entry.payer.nil? && instance_lapse_license&.expired?

      lapse_date + GRACE_PERIOD + 1.day
    end

    def reconcile_limit_block(entry)
      status = entry.namespace.status

      # Only this driver sets the block, so turning the flag off lifts every block it set. An instance
      # that is no longer connected lifts the blocks it got while it was.
      if !limit_block_enabled?(entry.mapping) || disconnected_instance?
        condition_call(entry, :unlimit_block) if status == LIMIT_BLOCKED_STATUS
        return
      end

      verdict = gitlab_com? ? payer_verdict(entry) : instance_verdict_for(entry)
      return unless verdict

      if verdict.blocked?
        condition_call(entry, :limit_block) unless status == LIMIT_BLOCKED_STATUS
      elsif verdict.allowed?
        if status == LIMIT_BLOCKED_STATUS || STATUSES_MASKING_LIMIT_BLOCK.include?(status)
          condition_call(entry, :unlimit_block)
        end
      end
    end

    def payer_verdict(entry)
      return unless entry.anchor_usable

      verdict = resolver.resolve(root_namespace_id: entry.namespace.billing_entity_id)
      record_unknown_verdict(verdict) if verdict.unknown?
      verdict
    end

    # @note The instance resolves whatever anchor a namespace holds, and the verdict applies only to a
    #   namespace with a usable anchor. A missing license can come from a bad sync, so it resolves nothing.
    # @return [UsageLimitResolver::Verdict, nil]
    def instance_verdict_for(entry)
      return unless instance_license

      verdict = instance_verdict
      verdict if entry.anchor_usable
    end

    # @note The answer is the instance's, so a run or a sweep asks once and counts it once.
    def instance_verdict
      verdict = resolver.resolve(root_namespace_id: nil)
      record_unknown_verdict(verdict) if verdict.unknown?
      verdict
    end
    strong_memoize_attr :instance_verdict

    # @note Off GitLab.com the license type decides the connection, and nothing checks that
    #   CustomersDot is reachable: an offline cloud license or a legacy license is disconnected.
    def disconnected_instance?
      return false if gitlab_com? || instance_license.nil?

      !instance_license.online_cloud_license?
    end

    def connected_instance?
      !!instance_license&.online_cloud_license?
    end

    def instance_license
      ::License.current
    end
    strong_memoize_attr :instance_license

    # @note The label carries a reason this code knows, or `other`, so a reason from CustomersDot
    #   that this code does not know adds no time series.
    def metric_block_reason(reason)
      return '' if reason.nil?
      return reason if METRIC_BLOCK_REASONS.include?(reason)

      'other'
    end

    def record_unknown_verdict(verdict)
      unknown_counter.increment(mode: mode.to_s, status: verdict.status.to_s,
        block_reason: metric_block_reason(verdict.block_reason))
      @alerting_faults += 1 if verdict.alerting?
    end

    def condition_call(entry, action)
      mapping = entry.mapping
      uuid = mapping.ar_namespace_id
      logger.info(log_data(mapping, message: 'billing state driver: condition call', action: action))

      case action
      when :suspend then client.suspend(uuid: uuid)
      when :unsuspend then client.unsuspend(uuid: uuid)
      when :limit_block then client.limit_block(uuid: uuid)
      when :unlimit_block then client.unlimit_block(uuid: uuid)
      end
    rescue Client::Error => e
      record_failure(mapping, action, e)
    end

    def record_failure(mapping, action, error)
      counts[:failed_call] += 1
      logger.warn(log_data(mapping,
        message: 'billing state driver: call failed',
        action: action,
        Labkit::Fields::HTTP_STATUS_CODE => error.status,
        Labkit::Fields::ERROR_MESSAGE => error.message,
        request_id: error.request_id))
    end

    # @note The driver acts for no user, so a log line names the organization and the namespace only.
    def log_data(mapping, **fields)
      {
        Labkit::Fields::CLASS_NAME => self.class.name,
        Labkit::Fields::GL_ORGANIZATION_ID => mapping.organization_id,
        ar_namespace_id: mapping.ar_namespace_id,
        mode: mode
      }.merge(fields)
    end

    def driver_enabled?(mapping)
      Feature.enabled?(:artifact_registry_billing_state_driver,
        ::Organizations::Organization.actor_from_id(mapping.organization_id))
    end

    # @note Off GitLab.com the instance is the unit the block acts on, so its flag takes no organization.
    def limit_block_enabled?(mapping)
      return usage_limit_enabled?(mapping) if gitlab_com?

      Feature.enabled?(:artifact_registry_instance_terms_block, :instance, type: :ops)
    end

    def usage_limit_enabled?(mapping)
      Feature.enabled?(:artifact_registry_usage_limit_block,
        ::Organizations::Organization.actor_from_id(mapping.organization_id))
    end

    def gitlab_com?
      ::Gitlab::Saas.feature_available?(:gitlab_com_subscriptions)
    end

    def today
      Time.current.utc.to_date
    end

    def registry_plan_uids
      ::GitlabSubscriptions::SystemDefined::Plan.uids_for_names(REGISTRY_PLANS)
    end
    strong_memoize_attr :registry_plan_uids

    # @note The service credential with no user: the driver acts for nobody.
    def client
      Client.new
    end
    strong_memoize_attr :client

    def resolver
      UsageLimitResolver.new
    end
    strong_memoize_attr :resolver

    def logger
      Logger.build
    end
    strong_memoize_attr :logger

    def run_counter
      ::Gitlab::Metrics.counter(:artifact_registry_billing_driver_runs_total,
        'Full runs of the Artifact Registry billing state driver, by whether a resolve answer ' \
          'counted toward the CustomersDot fault alert')
    end
    strong_memoize_attr :run_counter

    def unknown_counter
      ::Gitlab::Metrics.counter(:artifact_registry_billing_driver_resolve_unknown_total,
        'Resolve answers the billing state driver could not map to a usage-limit verdict')
    end
    strong_memoize_attr :unknown_counter
  end
end
