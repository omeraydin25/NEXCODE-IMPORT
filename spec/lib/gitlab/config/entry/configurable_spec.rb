# frozen_string_literal: true

require 'fast_spec_helper'

RSpec.describe Gitlab::Config::Entry::Configurable do
  let(:entry) do
    Class.new(Gitlab::Config::Entry::Node) do
      include Gitlab::Config::Entry::Configurable
    end
  end

  before do
    allow(entry).to receive(:default)
  end

  describe 'validations' do
    context 'when entry is a hash' do
      let(:instance) { entry.new({ key: 'value' }) }

      it 'correctly validates an instance' do
        expect(instance).to be_valid
      end
    end

    context 'when entry is not a hash' do
      let(:instance) { entry.new('ls') }

      it 'invalidates the instance' do
        expect(instance).not_to be_valid
      end
    end
  end

  describe 'configured entries' do
    let(:entry_class) { double('entry_class', default: nil) }

    before do
      entry.class_exec(entry_class) do |entry_class|
        entry :object, entry_class,
          description: 'test object',
          inherit: true,
          reserved: true,
          deprecation: { deprecated: '10.0', warning: '10.1', removed: '11.0', documentation: 'docs.gitlab.com' }
      end
    end

    describe '.nodes' do
      it 'has valid nodes' do
        expect(entry.nodes).to include(:object)
      end

      it 'creates a node factory' do
        factory = entry.nodes[:object]

        expect(factory).to be_an_instance_of(Gitlab::Config::Entry::Factory)
        expect(factory.deprecation).to eq(
          deprecated: '10.0',
          warning: '10.1',
          removed: '11.0',
          documentation: 'docs.gitlab.com'
        )
        expect(factory.description).to eq('test object')
        expect(factory.inheritable?).to be(true)
        expect(factory.reserved?).to be(true)
      end

      it 'returns a duplicated factory object' do
        first_factory = entry.nodes[:object]
        second_factory = entry.nodes[:object]

        expect(first_factory).not_to equal(second_factory)
      end
    end

    describe '.reserved_node_names' do
      before do
        entry.class_exec(entry_class) do |entry_class|
          entry :not_reserved, entry_class
        end
      end

      it 'returns all nodes with reserved: true' do
        expect(entry.reserved_node_names).to contain_exactly(:object)
      end
    end
  end

  describe '#compose!' do
    let(:entry_class) { Class.new(Gitlab::Config::Entry::Node) }
    let(:metadata) { {} }
    let(:instance) { entry.new({ first: 'a', second: 'b' }, **metadata) }

    before do
      entry.class_exec(entry_class) do |entry_class|
        entry :first, entry_class
        entry :second, entry_class
      end
    end

    shared_examples 'creating the entries' do
      it 'creates an entry for each node' do
        instance.compose!

        expect(instance[:first]).to have_attributes(value: 'a', key: :first, parent: instance)
        expect(instance[:second]).to have_attributes(value: 'b', key: :second, parent: instance)
      end
    end

    it_behaves_like 'creating the entries'

    it 'reads the nodes once and again for each node' do
      expect(entry).to receive(:nodes).exactly(3).times.and_call_original

      instance.compose!
    end

    context 'when ci_config_entry_create_dup_one_factory is set' do
      let(:metadata) { { ci_config_entry_create_dup_one_factory: true } }

      it_behaves_like 'creating the entries'

      it 'reads the nodes once' do
        expect(entry).to receive(:nodes).once.and_call_original

        instance.compose!
      end

      context 'when the child entries are configurable' do
        let(:entry_class) do
          Class.new(Gitlab::Config::Entry::Node) do
            include Gitlab::Config::Entry::Configurable

            entry :leaf, Gitlab::Config::Entry::Node
          end
        end

        let(:instance) { entry.new({ first: { leaf: 'a' }, second: { leaf: 'b' } }, **metadata) }

        it 'reads the nodes of the child class once for each child' do
          expect(entry_class).to receive(:nodes).twice.and_call_original

          instance.compose!
        end
      end
    end
  end
end
