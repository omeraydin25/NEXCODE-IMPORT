# frozen_string_literal: true

require 'spec_helper'

RSpec.describe PackageMetadata::DataObjects::PackageVersion, feature_category: :software_composition_analysis do
  describe '.create' do
    subject(:data_object) { described_class.create(data, 'npm') }

    let(:data) { { 'name' => 'left-pad', 'version' => '0.0.3', 'release_date' => '1442394237' } }

    it 'reads the version and converts the release date to a publish date' do
      expect(data_object).to have_attributes(
        purl_type: 'npm', name: 'left-pad', version: '0.0.3', published_at: Time.zone.at(1442394237)
      )
    end

    context 'with a pypi name' do
      subject(:data_object) { described_class.create(data, 'pypi') }

      let(:data) { super().merge('name' => 'Flask_Login') }

      it 'stores the name in purl canonical form' do
        expect(data_object).to have_attributes(purl_type: 'pypi', name: 'flask-login')
      end
    end

    context 'with a name the npm purl type keeps as given' do
      let(:data) { super().merge('name' => 'Left_Pad') }

      it { is_expected.to have_attributes(name: 'Left_Pad') }
    end

    context 'when the release date is an integer' do
      let(:data) { super().merge('release_date' => 1442394237) }

      it { is_expected.to have_attributes(published_at: Time.zone.at(1442394237)) }
    end

    context 'without a release date' do
      let(:data) { super().except('release_date') }

      it { is_expected.to have_attributes(published_at: nil) }
    end

    context 'with a state and fields it does not read' do
      let(:data) { super().merge('state' => 'withdrawn', 'checksum' => 'abc') }

      it { is_expected.to have_attributes(name: 'left-pad', version: '0.0.3') }
    end

    context 'when the release date is not a number' do
      let(:data) { super().merge('release_date' => 'not-a-date') }

      it { expect { data_object }.to raise_error(ArgumentError) }
    end

    context 'without a version' do
      let(:data) { super().except('version') }

      it { expect { data_object }.to raise_error(ArgumentError) }
    end

    context 'when the line has its own purl type' do
      let(:data) { super().merge('purl_type' => 'maven') }

      it { is_expected.to have_attributes(purl_type: 'npm') }
    end

    context 'when the release date is in milliseconds' do
      let(:data) { super().merge('release_date' => '1442394237000') }

      it { expect { data_object }.to raise_error(ArgumentError, /release_date/) }
    end

    context 'when the release date is negative' do
      let(:data) { super().merge('release_date' => '-5') }

      it { expect { data_object }.to raise_error(ArgumentError, /release_date/) }
    end

    context 'when the release date is not plain digits' do
      where(:release_date) { ['+5', '1_000', ' 12 ', '12.5'] }

      with_them do
        let(:data) { super().merge('release_date' => release_date) }

        it { expect { data_object }.to raise_error(ArgumentError, /release_date/) }
      end
    end

    context 'when the name contains a null byte' do
      let(:data) { super().merge('name' => "left\u0000pad") }

      it { expect { data_object }.to raise_error(ArgumentError, /null byte/) }
    end

    context 'when the version contains a null byte' do
      let(:data) { super().merge('version' => "0.0.3\u0000") }

      it { expect { data_object }.to raise_error(ArgumentError, /null byte/) }
    end

    context 'when the name is not valid UTF-8' do
      let(:data) { super().merge('name' => (+"left\xFFpad").force_encoding(Encoding::UTF_8)) }

      it { expect { data_object }.to raise_error(ArgumentError, /UTF-8/) }
    end

    context 'when the version is not a string' do
      let(:data) { super().merge('version' => 7) }

      it { expect { data_object }.to raise_error(ArgumentError, /UTF-8/) }
    end

    context 'when the line is not a JSON object' do
      let(:data) { [] }

      it { expect { data_object }.to raise_error(ArgumentError, /JSON object/) }
    end

    context 'when the release date is the last second of year 9999' do
      let(:data) { super().merge('release_date' => '253402300799') }

      it { is_expected.to have_attributes(published_at: Time.zone.at(253402300799)) }
    end

    context 'when the release date is in year 10000' do
      let(:data) { super().merge('release_date' => '253402300800') }

      it { expect { data_object }.to raise_error(ArgumentError, /release_date/) }
    end
  end
end
