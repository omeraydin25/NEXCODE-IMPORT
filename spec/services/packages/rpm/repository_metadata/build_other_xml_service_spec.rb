# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Packages::Rpm::RepositoryMetadata::BuildOtherXmlService, feature_category: :package_registry do
  describe '#execute' do
    subject(:build_xml) { described_class.new(data).execute }

    include_context 'with rpm package data'

    let(:data) { xml_update_params }
    let(:changelog_xpath) { "//package/changelog" }

    it 'adds all changelog nodes' do
      result = build_xml

      expect(result.xpath(changelog_xpath).count).to eq(data[:changelogs].count)
    end

    it 'set required date attribute' do
      result = build_xml

      data[:changelogs].each do |changelog|
        expect(result.at("#{changelog_xpath}[@date=\"#{changelog[:changelogtime]}\"]")).not_to be_nil
      end
    end
  end
end
