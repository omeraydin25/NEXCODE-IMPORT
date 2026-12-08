# frozen_string_literal: true

module Support
  # Test metrics fields that name the shared example a test ran from, so CI time can be
  # summed per shared example across every spec file that includes it.
  module SharedExampleMetrics
    EMPTY = { shared_example_name: '', shared_example_location: '' }.freeze

    class << self
      # @param example [RSpec::Core::Example]
      # @return [Hash] shared_example_name and shared_example_location. The test belongs to the
      #   innermost shared example whose definition contains the test, so a test written in the
      #   block passed to it_behaves_like belongs to the spec that wrote it. Both are empty
      #   strings when no shared example qualifies.
      def for(example)
        frame = owning_frame(example)
        return EMPTY unless frame

        {
          shared_example_name: frame.shared_group_name.to_s,
          shared_example_location: example.location.delete_prefix('./')
        }
      end

      private

      def owning_frame(example)
        test_file = File.expand_path(example.metadata[:file_path])
        test_line = example.metadata[:line_number]
        registry = RSpec.world.shared_example_group_registry
        lookup_contexts = example.example_group.parent_groups

        example.metadata.fetch(:shared_group_inclusion_backtrace, []).find do |frame|
          definition = registry.find(lookup_contexts, frame.shared_group_name)&.definition&.source_location
          definition && defined_in?(definition, frame.inclusion_location, test_file, test_line)
        end
      # The registry is private RSpec API. If a future RSpec changes it, the fields go empty
      # rather than raising inside the test metrics formatter, which would break the run.
      rescue StandardError
        nil
      end

      def defined_in?((definition_file, definition_line), inclusion_location, test_file, test_line)
        return false unless File.expand_path(definition_file) == test_file

        inclusion_file, inclusion_line = inclusion_location.to_s.match(/\A(.+?):(\d+)/)&.captures
        return true unless inclusion_file && File.expand_path(inclusion_file) == test_file

        # The definition and the block passed to it_behaves_like never overlap, so in a shared
        # example defined in the test's own file, the test's line says which one it is in.
        inclusion_line = inclusion_line.to_i
        definition_line < inclusion_line ? test_line < inclusion_line : test_line >= definition_line
      end
    end
  end
end
