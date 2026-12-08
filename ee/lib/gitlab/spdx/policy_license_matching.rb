# frozen_string_literal: true

module Gitlab
  module SPDX
    module PolicyLicenseMatching
      include Gitlab::Utils::StrongMemoize
      include ExpressionEvaluator

      LICENSE_REF_PREFIX = 'LicenseRef-'
      DOCUMENT_REF_PREFIX = 'DocumentRef-'
      LICENSE_REF_WILDCARD = 'LicenseRef-*'
      LICENSE_REF_PREFIX_DOWNCASE = LICENSE_REF_PREFIX.downcase.freeze
      DOCUMENT_REF_PREFIX_DOWNCASE = DOCUMENT_REF_PREFIX.downcase.freeze
      SPDX_VERSION_SUFFIX_PATTERN = /(?<version>\d+(?:\.\d+)+)\z/
      PLUS_SUFFIX_PATTERN = /\A(?<base>.+)\+\z/

      # Pre-computes value-derived data once per license value so that
      # downcased and resolved_id are not recomputed on every denied-name iteration.
      ValueMatchInfo = Data.define(:value, :downcased, :resolved_id) do
        def license_ref?
          downcased.start_with?(LICENSE_REF_PREFIX_DOWNCASE)
        end

        def document_ref?
          downcased.start_with?(DOCUMENT_REF_PREFIX_DOWNCASE)
        end
      end

      private

      # @note Serves both `evaluate` (allow-list) and `evaluate_violation` (deny-list); only the
      #   AND/OR dispatch in {Gitlab::SPDX::ExpressionEvaluator} carries allow/deny meaning.
      def evaluate_id(node, allowed_names)
        return true if evaluate_leaf(node.value, allowed_names)

        report_base_info = value_match_info(node.value)
        allowed_names.any? do |policy_name|
          next false unless policy_name.end_with?('+')

          policy_plus_covers_report_base?(policy_name, node.value, report_base_info)
        end
      end

      def evaluate_literal(node, allowed_names)
        allowed_names.include?(node.value)
      end

      def evaluate_plus(node, allowed_names)
        if license_ref_identifier?(node.value) || document_ref_identifier?(node.value)
          return allowed_names.any? { |policy_name| matches_policy_name?(value_match_info(node.value), policy_name) }
        end

        report_base = node.value.delete_suffix('+')
        report_base_info = value_match_info(report_base)
        allowed_names.any? { |policy_name| policy_plus_covers_report_base?(policy_name, report_base, report_base_info) }
      end

      def evaluate_fallback(node, allowed_names)
        allowed_names.include?(node.value.to_s)
      end

      def evaluate_leaf(value, allowed_names)
        info = value_match_info(value)
        allowed_names.any? { |policy_name| matches_policy_name?(info, policy_name) }
      end

      # @note `policy_name` is always `+`-suffixed from `evaluate_id`, but may be plain from `evaluate_plus`.
      def policy_plus_covers_report_base?(policy_name, report_base, report_base_info)
        return false if license_ref_identifier?(policy_name) || document_ref_identifier?(policy_name)
        return true if policy_name == report_base
        return true if matches_policy_name?(report_base_info, policy_name)

        policy_match = policy_name.match(PLUS_SUFFIX_PATTERN)
        return false unless policy_match

        policy_base = policy_match[:base]

        return true if spdx_version(policy_base).nil? && policy_base == report_base

        spdx_version_gte?(report_base, policy_base)
      end

      def spdx_version_gte?(report_base, policy_base)
        report_version = spdx_version(report_base)
        policy_version = spdx_version(policy_base)
        return false unless report_version && policy_version

        report_prefix = report_base.delete_suffix("-#{report_version}")
        policy_prefix = policy_base.delete_suffix("-#{policy_version}")
        return false unless report_prefix == policy_prefix

        report_parts = report_version.split('.').map(&:to_i)
        policy_parts = policy_version.split('.').map(&:to_i)
        length = [report_parts.length, policy_parts.length].max

        report_parts.fill(0, report_parts.length...length)
        policy_parts.fill(0, policy_parts.length...length)

        (report_parts <=> policy_parts) >= 0
      end

      def spdx_version(value)
        value.match(SPDX_VERSION_SUFFIX_PATTERN)&.[](:version)
      end

      def value_match_info(value)
        ValueMatchInfo.new(
          value: value,
          downcased: value.to_s.downcase,
          resolved_id: resolve_id(value)
        )
      end

      def matches_policy_name?(info, policy_name)
        if policy_name.casecmp(LICENSE_REF_WILDCARD) == 0
          info.license_ref?
        elsif case_insensitive_identifier_match?(policy_name, info)
          true
        else
          info.resolved_id == policy_name
        end
      end

      def case_insensitive_identifier_match?(policy_name, info)
        info.value.casecmp(policy_name) == 0 &&
          ((license_ref_identifier?(policy_name) && info.license_ref?) ||
            (document_ref_identifier?(policy_name) && info.document_ref?))
      end

      def license_ref_identifier?(value)
        value.to_s.downcase.start_with?(LICENSE_REF_PREFIX_DOWNCASE)
      end

      def document_ref_identifier?(value)
        value.to_s.downcase.start_with?(DOCUMENT_REF_PREFIX_DOWNCASE)
      end

      # @note Policies store names ("MIT License") but expressions carry IDs ("MIT"); unknown IDs stay as-is.
      def resolve_id(id)
        spdx_catalogue_map[id] || id
      end

      def spdx_catalogue_map
        Gitlab::SPDX::Catalogue.latest_active_licenses.to_h { |l| [l.id, l.name] }
      end
      strong_memoize_attr :spdx_catalogue_map
    end
  end
end
