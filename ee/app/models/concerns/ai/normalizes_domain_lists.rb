# frozen_string_literal: true

module Ai
  module NormalizesDomainLists
    extend ActiveSupport::Concern

    MAX_DOMAINS_PER_LIST = 500
    # Matches the 100-domain cap of the OpenAI and AgentCore search filters.
    MAX_WEB_SEARCH_DENIED_DOMAINS = 100
    VALID_DOMAIN_REGEX = /\A(\*\.)?([a-zA-Z0-9]([a-zA-Z0-9-]*[a-zA-Z0-9])?\.)+[a-zA-Z]{2,}\z/
    WILDCARD_PREFIX_REGEX = /\A(\*\.)+/
    MAX_DOMAIN_LENGTH = 253
    DOMAIN_LIST_LIMITS = {
      allowed_domains: MAX_DOMAINS_PER_LIST,
      denied_domains: MAX_DOMAINS_PER_LIST,
      web_search_denied_domains: MAX_WEB_SEARCH_DENIED_DOMAINS
    }.freeze

    included do
      before_validation :normalize_domain_lists
      validate :validate_domain_list_limits
      validate :validate_web_search_denied_domains_format, if: :will_save_change_to_web_search_denied_domains?
    end

    # Web search providers include subdomains automatically, so `*.example.com` means the same as
    # `example.com`, and a trailing dot marks a fully qualified name.
    def self.normalize(attribute, domains)
      return Array(domains).map(&:downcase) unless attribute == :web_search_denied_domains

      Array(domains).map do |domain|
        domain.to_s.strip.downcase.delete_suffix('.').sub(WILDCARD_PREFIX_REGEX, '')
      end.compact_blank.uniq
    end

    private

    def normalize_domain_lists
      DOMAIN_LIST_LIMITS.each_key do |attribute|
        self[attribute] = NormalizesDomainLists.normalize(attribute, self[attribute])
      end
    end

    # Only growth and newly added domains are checked, so lists saved before the limits existed can still shrink.
    def validate_domain_list_limits
      exceeded_limits = []
      too_long = false

      DOMAIN_LIST_LIMITS.each do |attribute, limit|
        next unless will_save_change_to_attribute?(attribute)

        previous_domains, domains = attribute_change_to_be_saved(attribute).map(&:to_a)
        exceeded_limits << limit if domains.size > limit && domains.size > previous_domains.size
        too_long ||= (domains - previous_domains).any? { |domain| domain.length > MAX_DOMAIN_LENGTH }
      end

      exceeded_limits.uniq.each do |limit|
        errors.add(:base, format(
          n_('Each domain list can contain at most %{count} domain.',
            'Each domain list can contain at most %{count} domains.', limit),
          count: limit
        ))
      end

      return unless too_long

      errors.add(:base, format(
        n_('Each domain can be at most %{count} character long.',
          'Each domain can be at most %{count} characters long.', MAX_DOMAIN_LENGTH),
        count: MAX_DOMAIN_LENGTH
      ))
    end

    # The list goes to the search provider, so entries that are not plain domains must not be stored.
    def validate_web_search_denied_domains_format
      invalid = web_search_denied_domains.grep_v(VALID_DOMAIN_REGEX)
      return if invalid.empty?

      errors.add(:base, format(_('Blocked websites contain invalid domains: %{domains}'), domains: invalid.join(', ')))
    end
  end
end
