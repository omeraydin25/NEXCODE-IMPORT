# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::HandlesRemovalOf, feature_category: :database do
  let(:service_class) do
    Class.new do
      include Gitlab::HandlesRemovalOf

      handles_removal_of :widgets, 'gadgets', by: :delete_widgets
    end
  end

  describe '.handles_removal_of' do
    it 'requires by:' do
      expect { service_class.handles_removal_of(:sprockets) }.to raise_error(ArgumentError, /by/)
    end
  end

  describe '.removal_handlers' do
    it 'maps each declared table, as a string, to its handler' do
      expect(service_class.removal_handlers).to eq('widgets' => :delete_widgets, 'gadgets' => :delete_widgets)
    end

    it 'accumulates tables across multiple declarations' do
      service_class.handles_removal_of(:sprockets, by: :dependent)

      expect(service_class.removal_handlers)
        .to eq('widgets' => :delete_widgets, 'gadgets' => :delete_widgets, 'sprockets' => :dependent)
    end

    context 'with a subclass' do
      let(:subclass) do
        Class.new(service_class) do
          handles_removal_of :sprockets, by: :delete_sprockets
        end
      end

      it 'includes tables declared by ancestors' do
        expect(subclass.removal_handlers.keys).to contain_exactly('widgets', 'gadgets', 'sprockets')
      end

      it 'exposes only its own declarations through own_removal_handlers' do
        expect(subclass.own_removal_handlers).to eq('sprockets' => :delete_sprockets)
      end

      it 'does not leak subclass declarations into the parent' do
        expect(subclass.removal_handlers).to include('sprockets')
        expect(service_class.removal_handlers.keys).to contain_exactly('widgets', 'gadgets')
      end
    end
  end
end
