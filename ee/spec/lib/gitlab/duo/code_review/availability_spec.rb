# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Duo::CodeReview::Availability, feature_category: :dap_code_review do
  using RSpec::Parameterized::TableSyntax

  shared_examples 'a method delegated to the availability class' do |method_name, only: nil|
    subject(:available) { ::Gitlab::Duo::CodeReview.public_send(method_name, container) }

    containers = [
      [:project,             ::Project,            Gitlab::Duo::CodeReview::Availability::Project],
      [:group,               ::Group,              Gitlab::Duo::CodeReview::Availability::Namespace],
      [:namespace,           ::Namespace,          Gitlab::Duo::CodeReview::Availability::Namespace],
      [:application_setting, ::ApplicationSetting, Gitlab::Duo::CodeReview::Availability::Instance]
    ]
    supported, unsupported = containers.partition do |_, container_class, _|
      only.nil? || Array.wrap(only).any? { |klass| container_class <= klass }
    end

    context 'with a supported container' do
      where(:container_factory, :container_class, :availability_class) { supported }

      with_them do
        let(:container) { build_stubbed(container_factory) }

        it 'delegates to the availability class for the container' do
          expect_next_instance_of(availability_class, container) do |instance|
            expect(instance).to receive(method_name).and_return(true)
          end

          expect(available).to be(true)
        end
      end
    end

    if unsupported.any?
      context 'with a container the method does not accept' do
        where(:container_factory, :container_class, :availability_class) { unsupported }

        with_them do
          let(:container) { build_stubbed(container_factory) }

          it 'raises an error without building the availability class' do
            expect(availability_class).not_to receive(:new)

            expect { available }.to raise_error(ArgumentError, "Unsupported container type: #{container.class}")
          end
        end
      end
    end

    context 'with an unsupported container' do
      let(:container) { build_stubbed(:user) }

      it 'raises an error' do
        expect { available }.to raise_error(ArgumentError, 'Unsupported container type: User')
      end
    end
  end

  describe '.available?' do
    it_behaves_like 'a method delegated to the availability class', :available?
  end

  describe '.automatic_review_available?' do
    it_behaves_like 'a method delegated to the availability class', :automatic_review_available?
  end

  describe '.level_settings_available?' do
    it_behaves_like 'a method delegated to the availability class', :level_settings_available?
  end

  describe '.default_level' do
    it_behaves_like 'a method delegated to the availability class', :default_level
  end

  describe '.decisions_settings_available?' do
    it_behaves_like 'a method delegated to the availability class', :decisions_settings_available?
  end

  describe '.dap_available?' do
    it_behaves_like 'a method delegated to the availability class', :dap_available?, only: [::Project, ::Namespace]
  end

  describe '.approval_counts_available?' do
    it_behaves_like 'a method delegated to the availability class', :approval_counts_available?, only: ::Project
  end
end
