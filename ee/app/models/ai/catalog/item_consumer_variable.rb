# frozen_string_literal: true

module Ai
  module Catalog
    class ItemConsumerVariable < ApplicationRecord
      self.table_name = 'ai_catalog_item_consumer_variables'

      KEY_REGEX = /\A[a-zA-Z_][a-zA-Z0-9_]*\z/
      MAX_KEY_LENGTH = 255
      MAX_VALUE_LENGTH = 10_000
      MAX_VARIABLES_PER_CONSUMER = 20
      # Keys GitLab sets for the run or that CI, the shell and common tools read, so a flow variable cannot
      # override them or redirect the service account's token. Not a sandbox: where a flow runs `setup_script`,
      # a Maintainer can already run any command, so this does not try to block every code-running key.
      RESERVED_KEY_PREFIXES = %w[
        CI_ GITLAB_ DUO_ GIT_ AI_FLOW_ AGENT_PLATFORM_ FF_ GLAB_ ORBIT_ RUNNER_ KUBERNETES_ LD_ NODE_ SSL_
        NPM_CONFIG_
      ].freeze
      RESERVED_KEYS = %w[
        GET_SOURCES_ATTEMPTS LOG_LEVEL LANGSMITH_TRACE TMPDIR CLAUDE_CODE_TMPDIR
        PATH HOME XDG_CONFIG_HOME BASH_ENV ENV SHELL SHELLOPTS IFS
        PYTHONPATH PYTHONHOME PYTHONUSERBASE PERL5OPT PERL5LIB PERLLIB RUBYOPT RUBYLIB GCONV_PATH
        JAVA_TOOL_OPTIONS _JAVA_OPTIONS JDK_JAVA_OPTIONS APT_CONFIG OPENSSL_CONF OPENSSL_MODULES OPENSSL_ENGINES
        HTTP_PROXY HTTPS_PROXY ALL_PROXY NO_PROXY CURL_CA_BUNDLE REQUESTS_CA_BUNDLE DOCKER_AUTH_CONFIG
      ].freeze

      encrypts :value

      belongs_to :item_consumer, class_name: 'Ai::Catalog::ItemConsumer',
        foreign_key: :ai_catalog_item_consumer_id, inverse_of: :variables, optional: false
      belongs_to :project, optional: true
      belongs_to :group, optional: true

      populate_sharding_key :project_id, source: :item_consumer
      populate_sharding_key :group_id, source: :item_consumer

      validates :key, presence: true,
        length: { maximum: MAX_KEY_LENGTH,
                  message: ->(*) { s_('AICatalog|must be 255 characters or fewer') } },
        format: { with: KEY_REGEX, message: ->(*) { s_("AICatalog|can contain only letters, digits, and '_'.") } },
        uniqueness: { scope: :ai_catalog_item_consumer_id,
                      message: ->(*) { s_('AICatalog|is already used by a variable of this flow') } }
      validate :key_not_reserved
      validates :value, presence: { message: ->(*) { s_('AICatalog|cannot be blank') } },
        length: { maximum: MAX_VALUE_LENGTH,
                  message: ->(*) { s_('AICatalog|must be 10,000 characters or fewer') } },
        json_schema: { filename: 'ai_catalog_item_consumer_variable_value', size_limit: 16.kilobytes }
      validates :masked, inclusion: { in: [true, false] }
      # Runner variables are raw (see #to_hash_variable), so CI masks them with the raw rule.
      validates :value, format: { with: ::Ci::Maskable::MASK_AND_RAW_REGEX, message: ->(*) {
        s_('AICatalog|cannot be masked because it must have at least 8 characters and no spaces')
      } }, allow_blank: true, if: :masked?
      validates_with ExactlyOnePresentValidator, fields: [:project, :group]
      validate :new_value_when_unmasking

      scope :for_project, ->(project_id) { where(project_id: project_id) }
      scope :for_group, ->(group_id) { where(group_id: group_id) }
      scope :for_item_consumer, ->(item_consumer) { where(item_consumer: item_consumer) }
      scope :order_by_key_asc, -> { reorder(key: :asc) }
      scope :including_item_consumer, -> { preload(item_consumer: [:project, :group]) }

      def key=(new_key)
        super(new_key&.strip)
      end

      # @note `encrypts` ignores an identical value, so a re-entered value would not count as entered.
      def value=(new_value)
        super
        value_will_change!
      end

      def to_hash_variable
        { key: key, value: value, public: false, masked: masked?, raw: true }
      end

      private

      def key_not_reserved
        return if key.blank?

        upcased = key.upcase
        return unless RESERVED_KEYS.include?(upcased) || upcased.start_with?(*RESERVED_KEY_PREFIXES)

        errors.add(:key, s_('AICatalog|is reserved by GitLab. Use a different name'))
      end

      # @note A masked value is never returned, so making it visible would expose a secret nobody re-entered.
      def new_value_when_unmasking
        return unless persisted? && masked_changed?(from: true, to: false) && !value_changed?

        errors.add(:value, s_('AICatalog|must be entered again to make the variable visible'))
      end
    end
  end
end
