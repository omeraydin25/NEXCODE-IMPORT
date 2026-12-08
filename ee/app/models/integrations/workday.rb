# frozen_string_literal: true

module Integrations
  class Workday < Integration
    # The test makes three calls inside one web request, which is stopped after 60 seconds.
    # A call can take up to twice the time that is left, so the three share less than half of that.
    TEST_TIMEOUT = 20.seconds

    # The integration describes one tenant, so it exists only on a top-level group.
    validates :group, presence: true, top_level_group: true

    # Matches the partial index index_integrations_on_type_new_id_when_active_and_has_group.
    scope :active_for_groups, -> { active.where.not(group_id: nil) }
    # The plan is loaded for the licensed feature check on GitLab.com.
    scope :including_group_and_plan, -> { preload(group: [:route, :gitlab_subscription]) }

    with_options if: :connection_details_required? do
      validates :people_report_url, :workforce_units_report_url, :token_url,
        presence: true,
        public_url: { schemes: %w[https], allow_blank: true }
      validates :client_id, :client_secret, :refresh_token, presence: true
    end

    field :people_report_url,
      exposes_secrets: true,
      required: true,
      title: -> { s_('WorkdayIntegration|People report URL') },
      help: -> { s_('WorkdayIntegration|Workday report that lists people.') },
      placeholder: 'https://wd2-impl-services1.workday.com/ccx/service/customreport2/tenant/owner/people?format=json'

    field :workforce_units_report_url,
      exposes_secrets: true,
      required: true,
      title: -> { s_('WorkdayIntegration|Workforce units report URL') },
      help: -> { s_('WorkdayIntegration|Workday report that lists supervisory organizations.') },
      placeholder: 'https://wd2-impl-services1.workday.com/ccx/service/customreport2/tenant/owner/units?format=json'

    field :token_url,
      exposes_secrets: true,
      required: true,
      title: -> { s_('WorkdayIntegration|Token URL') },
      help: -> { s_('WorkdayIntegration|Token endpoint of the Workday API client.') },
      placeholder: 'https://wd2-impl-services1.workday.com/ccx/oauth2/tenant/token'

    field :client_id,
      required: true,
      title: -> { s_('WorkdayIntegration|Client ID') },
      help: -> { s_('WorkdayIntegration|Client ID of the Workday API client.') }

    field :client_secret,
      type: :password,
      required: true,
      title: -> { s_('WorkdayIntegration|Client secret') },
      help: -> { s_('WorkdayIntegration|Client secret of the Workday API client.') },
      non_empty_password_title: -> { s_('WorkdayIntegration|New client secret') },
      non_empty_password_help: -> { s_('WorkdayIntegration|Leave blank to use your current client secret.') }

    field :refresh_token,
      type: :password,
      required: true,
      title: -> { s_('WorkdayIntegration|Refresh token') },
      help: -> { s_('WorkdayIntegration|Refresh token generated for the Workday API client.') },
      non_empty_password_title: -> { s_('WorkdayIntegration|New refresh token') },
      non_empty_password_help: -> { s_('WorkdayIntegration|Leave blank to use your current refresh token.') }

    def self.title
      'Workday'
    end

    def self.description
      s_('WorkdayIntegration|Import your workforce hierarchy from Workday.')
    end

    def self.help
      s_('WorkdayIntegration|Connect GitLab to the Workday reports that list your people and workforce units.')
    end

    def self.to_param
      'workday'
    end

    def self.supported_events
      []
    end

    # @param group [Group]
    # @return [Boolean]
    def self.available_for_group?(group)
      group.root? &&
        ::Feature.enabled?(:workday_integration, group) &&
        group.licensed_feature_available?(:workforce_hierarchies)
    end

    # @param groups [Array<Group>]
    # @return [Array<Integer>] IDs of the groups that have an active integration
    # @note A group has at most one Workday integration, so the number of groups bounds the result.
    def self.active_group_ids(groups)
      active.where(group_id: groups).limit(groups.size).pluck(:group_id)
    end

    # @param group [Group]
    # @return [Integrations::Workday, nil] the saved integration, whether or not it is active or available
    def self.find_for_group(group)
      find_by(group_id: group.id)
    end

    # @note The secrets belong to the tenant and are not copied to subgroups or projects.
    def propagatable?
      false
    end

    def testable?
      true
    end

    # @param _data [Hash, nil] sample event data, which this integration does not use
    # @return [Hash] `success`, and in `result` one sentence per report that failed
    def test(_data)
      # Validation clears the saved secrets when a URL changed and they were not entered again,
      # so the test cannot send them to a new host. The context applies the rules of an active
      # integration, so the secrets are never sent to a URL that is not HTTPS.
      return { success: false, result: errors.full_messages.to_sentence } unless valid?(:connection_test)

      failures = ::Workforce::Sources::Workday.new(self, total_timeout: TEST_TIMEOUT).probe.reject(&:ok?)

      { success: failures.empty?, result: failures.map { |failure| probe_message(failure) }.join(' ') }
    end

    # @note Deleted in batches, so that destroying the integration does not cascade over a
    #   whole tenant through the foreign key. Call it outside a transaction.
    def delete_workforce_hierarchy
      ::Workforce::Hierarchy.delete_for_tenant(group: group)
    end

    private

    def connection_details_required?
      activated? || validation_context == :connection_test
    end

    def probe_message(probe)
      case probe.report
      when :token then token_message(probe)
      when :people then people_report_message(probe)
      else workforce_units_report_message(probe)
      end
    end

    def token_message(probe)
      case probe.status
      when :authentication_failed
        s_('WorkdayIntegration|Workday rejected the client ID, client secret, or refresh token.')
      when :unreachable
        s_('WorkdayIntegration|Could not connect to the Workday token URL.')
      when :invalid_format
        s_('WorkdayIntegration|The response from the Workday token URL is not in the expected format.')
      else
        raise ArgumentError, "unknown probe status: #{probe.status}"
      end
    end

    def people_report_message(probe)
      case probe.status
      when :authentication_failed
        s_('WorkdayIntegration|Workday rejected the credentials for the people report.')
      when :unreachable
        s_('WorkdayIntegration|Could not connect to Workday for the people report.')
      when :invalid_format
        s_('WorkdayIntegration|The people report is not in the expected format.')
      when :too_large
        format(s_('WorkdayIntegration|The people report is larger than %{limit}.'), limit: report_size_limit)
      when :empty
        s_('WorkdayIntegration|The people report returned no rows.')
      when :missing_columns
        format(
          s_('WorkdayIntegration|The people report is missing these columns: %{columns}.'),
          columns: probe.missing_columns.join(', ')
        )
      else
        raise ArgumentError, "unknown probe status: #{probe.status}"
      end
    end

    def workforce_units_report_message(probe)
      case probe.status
      when :authentication_failed
        s_('WorkdayIntegration|Workday rejected the credentials for the workforce units report.')
      when :unreachable
        s_('WorkdayIntegration|Could not connect to Workday for the workforce units report.')
      when :invalid_format
        s_('WorkdayIntegration|The workforce units report is not in the expected format.')
      when :too_large
        format(s_('WorkdayIntegration|The workforce units report is larger than %{limit}.'), limit: report_size_limit)
      when :empty
        s_('WorkdayIntegration|The workforce units report returned no rows.')
      when :missing_columns
        format(
          s_('WorkdayIntegration|The workforce units report is missing these columns: %{columns}.'),
          columns: probe.missing_columns.join(', ')
        )
      else
        raise ArgumentError, "unknown probe status: #{probe.status}"
      end
    end

    def report_size_limit
      ActiveSupport::NumberHelper.number_to_human_size(::Workforce::Sources::Workday::Client::MAX_RESPONSE_SIZE)
    end
  end
end
