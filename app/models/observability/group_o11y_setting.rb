# frozen_string_literal: true

module Observability
  class GroupO11ySetting < ApplicationRecord
    include Gitlab::Utils::StrongMemoize

    GITLAB_O11Y_HOST_REGEX = /\A(?<name>.+)\.gitlab-o11y\.com\z/i
    SAAS_HUMANIZED_ATTRIBUTES = {
      o11y_service_url: 'O11y service name'
    }.freeze
    SELF_MANAGED_HUMANIZED_ATTRIBUTES = {
      o11y_service_url: 'O11y service URL'
    }.freeze
    SETUP_WINDOW = 5.minutes
    URL_ATTRIBUTES = %i[o11y_service_url o11y_otel_url o11y_mcp_url].freeze
    EXPORT_VARIABLE_KEY = 'GITLAB_OBSERVABILITY_EXPORT'

    ExportVariable = Data.define(:variable, :inherited)

    belongs_to :namespace, foreign_key: :group_id, inverse_of: :observability_group_o11y_setting
    # Deprecated aliases retained until Part 2 (issue #119) lands and call sites are
    # migrated to `namespace`. The underlying FK column is still `group_id`.
    alias_method :group, :namespace
    alias_method :group=, :namespace=

    validates :o11y_service_url, length: { maximum: 255 }, addressable_url: { message: 'is invalid' }
    validates :o11y_otel_url, length: { maximum: 255 },
      addressable_url: { message: 'is invalid' }, allow_blank: true
    validates :o11y_mcp_url, length: { maximum: 255 },
      addressable_url: { message: 'is invalid' }, allow_blank: true
    validate :validate_email_format
    validate :validate_url_hosts
    encrypts :o11y_service_password, :o11y_service_post_message_encryption_key
    validates :o11y_service_password, length: { maximum: 510 },
      json_schema: {
        filename: 'o11y_service_password',
        size_limit: 64.kilobytes,
        message: 'is invalid'
      }
    validates :o11y_service_post_message_encryption_key, length: { maximum: 510 },
      json_schema: {
        filename: 'o11y_service_post_message_encryption_key',
        size_limit: 64.kilobytes,
        message: 'is invalid'
      }

    scope :with_namespace, -> { includes(namespace: :route) }
    # Deprecated alias retained until call sites migrate to `with_namespace`.
    scope :with_group, -> { with_namespace }
    scope :search_by_group_id, ->(group_id) { where(group_id: group_id) }

    attr_writer :o11y_service_name

    def self.find_by_group_id(group_id)
      find_by(group_id: group_id)
    end

    def self.human_attribute_name(attribute, *options)
      humanized_attributes[attribute.to_sym] || super
    end

    # The form shows a service name on GitLab.com and a service URL elsewhere,
    # so validation errors have to name whichever field the admin can see.
    def self.humanized_attributes
      hosted_service? ? SAAS_HUMANIZED_ATTRIBUTES : SELF_MANAGED_HUMANIZED_ATTRIBUTES
    end

    # True when the observability service is the GitLab-hosted fleet, where the
    # URL is always derived from a service name rather than entered directly.
    # Overridden in EE, which is where this can be true.
    def self.hosted_service?
      false
    end

    def self.observability_setting_for(resource)
      return unless resource

      namespace = resource.is_a?(Project) ? resource.namespace : resource
      return unless namespace.is_a?(Namespace)

      ancestor_ids = namespace.traversal_ids.reverse
      return if ancestor_ids.empty?

      # Find the first setting matching any ancestor, maintaining hierarchy order
      # by using array_position to preserve the order from ancestor_ids.
      # For personal (user) namespaces, traversal_ids is [id], so this matches
      # only a setting on the user namespace itself.
      group_id_attribute = arel_table[:group_id]
      array_sql = "array_position(ARRAY[#{ancestor_ids.join(',')}]::bigint[], " \
        "#{group_id_attribute.relation.name}.#{group_id_attribute.name})"
      where(group_id: ancestor_ids)
        .order(Arel.sql(array_sql))
        .first
    end

    # @note Nearest group wins, matching how pipelines resolve group CI/CD variables.
    #   Environment scope is ignored, as in #gitlab_observability_export_variable.
    # @param group [Group]
    # @return [ExportVariable, nil] the variable, and whether it comes from an ancestor
    def self.nearest_export_variable_for(group)
      hierarchy_ids = group.traversal_ids.reverse
      variable = ::Ci::GroupVariable.for_groups(hierarchy_ids).by_key(EXPORT_VARIABLE_KEY)
        .min_by { |group_variable| hierarchy_ids.index(group_variable.group_id) }
      return unless variable

      ExportVariable.new(variable: variable, inherited: variable.group_id != group.id)
    end

    def o11y_service_name
      @o11y_service_name || name_from_url || name_from_group
    end

    def form_o11y_service_name
      @o11y_service_name.presence || name_from_url
    end

    def name_from_url
      return unless o11y_service_url

      match = Addressable::URI.parse(o11y_service_url).host&.match(GITLAB_O11Y_HOST_REGEX)
      match[:name] if match
    rescue Addressable::URI::InvalidURIError
      nil
    end

    def name_from_group
      group&.full_path&.to_s&.tr('/', '-')
    end

    def validate_email_format
      if o11y_service_user_email.blank?
        errors.add(:o11y_service_user_email, I18n.t(:invalid, scope: 'activerecord.errors.messages'))
        return
      end

      return if ValidateEmail.valid?(o11y_service_user_email)

      errors.add(:o11y_service_user_email, I18n.t(:invalid, scope: 'valid_email.validations.email'))
    end

    # Rejects fragment (`#`) or userinfo (`@`) components, which let a crafted
    # value make the parsed host resolve to a different host than the URL string
    # appears to reference, enabling SSRF/credential exfiltration.
    def validate_url_hosts
      URL_ATTRIBUTES.each { |attribute| validate_url_host(attribute) }
    end

    def validate_url_host(attribute)
      value = read_attribute(attribute)
      return if value.blank?

      uri = Addressable::URI.parse(value)
      return if uri.fragment.blank? && uri.userinfo.blank?

      errors.add(attribute, 'is invalid')
    rescue Addressable::URI::InvalidURIError
      errors.add(attribute, 'is invalid')
    end

    # Returns the group-level GITLAB_OBSERVABILITY_EXPORT CI variable.
    # For personal (user) namespaces this always returns nil; use
    # #observability_export_variable_for(project) instead.
    def gitlab_observability_export_variable
      return unless namespace.is_a?(Group)

      namespace.variables.by_key(EXPORT_VARIABLE_KEY).first
    end
    strong_memoize_attr :gitlab_observability_export_variable

    # Namespace-aware lookup: checks group variables for groups, project
    # variables for personal namespaces. The +project+ argument is only
    # required for personal namespaces and is ignored for groups.
    def observability_export_variable_for(project = nil)
      if namespace.is_a?(Group)
        gitlab_observability_export_variable
      elsif project
        project.variables.by_key(EXPORT_VARIABLE_KEY).first
      end
    end

    def provisioning?
      within_provisioning_window? || new_record?
    end

    def otel_http_endpoint
      address = otel_address
      return unless address

      "http://#{address}:4318"
    end

    def otel_grpc_endpoint
      address = otel_address
      return unless address

      "http://#{address}:4317"
    end

    def otel_https_endpoint
      otel_url = o11y_otel_url
      return unless otel_url

      uri = Addressable::URI.parse(otel_url)
      "https://#{uri.host}:#{uri.port || 14318}"
    end

    def otel_grpcs_endpoint
      address = otel_address
      return unless address

      "https://#{address}:14317"
    end

    def otel_address
      otel_url = o11y_otel_url
      return unless otel_url

      Addressable::URI.parse(otel_url).host
    end

    def o11y_otel_url
      super.presence || default_service_url { |name| "https://#{name}.otel.gitlab-o11y.com:14318" }
    end

    def o11y_mcp_url
      super.presence || default_service_url { |name| "https://#{name}.mcp.gitlab-o11y.com/mcp" }
    end

    def read_attribute_for_validation(attribute)
      return read_attribute(attribute) if %i[o11y_otel_url o11y_mcp_url].include?(attribute.to_sym)

      super
    end

    private

    def default_service_url
      url_name = name_from_url
      return unless default_service_url?(url_name)

      yield(@o11y_service_name || url_name || name_from_group)
    end

    def default_service_url?(url_name)
      url_name.present? || (self.class.hosted_service? && o11y_service_url.blank?)
    end

    def within_provisioning_window?
      return false unless persisted?

      Time.current.before?(created_at + SETUP_WINDOW)
    end
  end
end

Observability::GroupO11ySetting.prepend_mod
