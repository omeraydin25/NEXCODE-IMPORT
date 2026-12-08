# frozen_string_literal: true

require 'fast_spec_helper'
require 'rspec/core/sandbox'

require_relative '../support/shared_example_metrics'

RSpec.describe Support::SharedExampleMetrics, feature_category: :tooling do # rubocop:disable RSpec/SpecFilePathFormat -- support_specs is the conventional location for specs testing spec/support files
  # Shared examples defined through eval report this file name as their source, as if they
  # lived in a support file rather than in this spec.
  let(:shared_file) { '/repo/spec/support/shared_examples/probe_shared_examples.rb' }
  let(:empty) { { shared_example_name: '', shared_example_location: '' } }

  let(:definitions) do
    <<~RUBY
      RSpec.shared_examples 'outer thing' do
        it 'outer test' do; end

        it_behaves_like 'inner thing'
      end

      RSpec.shared_examples 'inner thing' do
        it 'inner test' do; end
      end

      RSpec.shared_context 'a context' do
        it 'context test' do; end
      end
    RUBY
  end

  # @param shared_definitions [String] Ruby source that defines the shared examples
  # @param registry_error [Boolean] whether the shared example lookup raises
  # @return [Hash{String => Hash}] metrics for each test in the group built from the block, or
  #   without a block, in the group that shared_definitions returns, keyed by the test's description
  def metrics_for(shared_definitions, registry_error: false, &block)
    RSpec::Core::Sandbox.sandboxed do
      defined = eval(shared_definitions, TOPLEVEL_BINDING, shared_file, 1) # rubocop:disable Security/Eval -- gives the shared examples a source file other than this spec
      group = block ? RSpec.describe('Probe', &block) : defined
      allow(RSpec.world).to receive(:shared_example_group_registry).and_raise(NoMethodError) if registry_error

      group.descendants.flat_map(&:examples).to_h do |example|
        [example.description, described_class.for(example)]
      end
    end
  end

  describe '.for' do
    it 'returns empty strings for a test outside any shared example' do
      metrics = metrics_for(definitions) { it 'plain test' }

      expect(metrics['plain test']).to eq(empty)
    end

    it 'returns the shared example name and the test location in the file that defines it' do
      metrics = metrics_for(definitions) { it_behaves_like 'inner thing' }

      expect(metrics['inner test']).to eq(
        shared_example_name: 'inner thing',
        shared_example_location: "#{shared_file}:8"
      )
    end

    it 'returns the innermost shared example when one includes another' do
      metrics = metrics_for(definitions) { it_behaves_like 'outer thing' }

      expect(metrics['outer test']).to include(shared_example_name: 'outer thing')
      expect(metrics['inner test']).to include(shared_example_name: 'inner thing')
    end

    it 'covers include_examples and include_context' do
      metrics = metrics_for(definitions) do
        include_examples 'inner thing'
        include_context 'a context'
      end

      expect(metrics['inner test']).to include(shared_example_name: 'inner thing')
      expect(metrics['context test']).to include(shared_example_name: 'a context')
    end

    it 'returns empty strings for a test written in the block passed to it_behaves_like' do
      metrics = metrics_for(definitions) do
        it_behaves_like 'inner thing' do
          it 'customization test'
        end
      end

      expect(metrics['inner test']).to include(shared_example_name: 'inner thing')
      expect(metrics['customization test']).to eq(empty)
    end

    context 'when the shared example is defined in the same file as the spec that includes it' do
      it 'returns empty strings for a test written in the block passed to it_behaves_like' do
        metrics = metrics_for(<<~RUBY)
          RSpec.shared_examples 'local thing' do
            it 'local test' do; end
          end

          RSpec.describe 'Probe' do
            it_behaves_like 'local thing' do
              it 'customization test' do; end
            end
          end
        RUBY

        expect(metrics['local test']).to eq(
          shared_example_name: 'local thing',
          shared_example_location: "#{shared_file}:2"
        )
        expect(metrics['customization test']).to eq(empty)
      end

      it 'tells the two apart when the definition comes after the it_behaves_like call' do
        metrics = metrics_for(<<~RUBY)
          body = proc do
            it_behaves_like 'local thing' do
              it 'customization test' do; end
            end
          end

          RSpec.shared_examples 'local thing' do
            it 'local test' do; end
          end

          RSpec.describe('Probe', &body)
        RUBY

        expect(metrics['local test']).to eq(
          shared_example_name: 'local thing',
          shared_example_location: "#{shared_file}:8"
        )
        expect(metrics['customization test']).to eq(empty)
      end
    end

    it 'converts a shared example named by a symbol to a string' do
      metrics = metrics_for("RSpec.shared_examples(:symbol_thing) { it('symbol test') { nil } }") do
        it_behaves_like :symbol_thing # rubocop:disable RSpec/SharedExamples -- this test is about symbol names
      end

      expect(metrics['symbol test']).to include(shared_example_name: 'symbol_thing')
    end

    it 'returns empty strings when the shared example lookup raises' do
      metrics = metrics_for(definitions, registry_error: true) { it_behaves_like 'inner thing' }

      expect(metrics['inner test']).to eq(empty)
    end
  end
end
