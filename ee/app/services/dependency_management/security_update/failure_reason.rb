# frozen_string_literal: true

module DependencyManagement
  module SecurityUpdate
    # Maps the updater's failed_dependencies reasons to text a maintainer reads in the tracking table.
    # It returns plain data; the merge request description helper formats it for a table cell.
    module FailureReason
      TEXTS = {
        'Dependabot::DependencyFileNotResolvable' =>
          'The package manager could not resolve the dependencies with this update.',
        'Dependabot::PrivateSourceTimedOut' => 'A private package registry did not respond in time.',
        'Updater::AdvisoryNotApplicable' => 'No advisory covers the installed version.',
        'Updater::SecurityFixExcludedByPolicy' => 'A fixed version exists, but the upgrade policy does not allow it.',
        'Updater::SecurityFixBlockedByRequirements' =>
          "A fixed version exists, but the project's version requirements do not allow it.",
        'Updater::NoSecurityFixAvailable' => 'No fixed version is available yet.'
      }.freeze

      # The resolver's class. At file_update it means the updater dropped the dependency after a conflict.
      CONFLICT_CLASSES = %w[Dependabot::DependencyFileNotResolvable].freeze
      # Cargo re-raises its own resolver failure instead of DependencyFileNotResolvable when the message names
      # the dependency being updated.
      SUBPROCESS_FAILED = 'Dependabot::SharedHelpers::HelperSubprocessFailed'
      CARGO_CONFLICT = 'failed to select a version'

      # The updater raises a plain RuntimeError for a stale advisory, so the message identifies it.
      STALE_ADVISORY = 'RuntimeError: Dependency not vulnerable!'
      STALE_ADVISORY_TEXT = 'The installed version is no longer affected by the advisory.'
      GENERIC_TEXT = 'The update could not be completed. The workload job log has the details.'

      def self.text_for(reason)
        reason = reason.to_s
        return STALE_ADVISORY_TEXT if reason.start_with?(STALE_ADVISORY)

        TEXTS.fetch(reason_class(reason), GENERIC_TEXT)
      end

      # Any other class keeps its own sentence or the generic one, except Cargo's resolver failure at file_update.
      def self.conflict?(reason, stage:)
        return false unless stage == 'file_update'

        reason = reason.to_s
        klass = reason_class(reason)
        CONFLICT_CLASSES.include?(klass) || (klass == SUBPROCESS_FAILED && message(reason).include?(CARGO_CONFLICT))
      end

      # The reason can spell a name in another case and end a sentence on it. A path separator or scope
      # around a name means it is part of a longer one, such as `core` in `@babel/core`.
      def self.conflicting_names(reason, updated_names)
        text = message(reason.to_s)

        updated_names.compact_blank.uniq(&:downcase).select do |name|
          text.match?(%r{(?<![\w./@:-])#{Regexp.escape(name)}(?!\.?[\w/-])}i)
        end
      end

      # Class names hold `::`, so split at the colon and space that end the class.
      def self.reason_class(reason)
        reason.split(': ', 2).first.to_s.strip
      end

      def self.message(reason)
        reason.split(': ', 2).second.to_s
      end
      private_class_method :reason_class, :message
    end
  end
end
