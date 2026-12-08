# frozen_string_literal: true

RSpec.shared_examples 'an age rule schema' do
  using RSpec::Parameterized::TableSyntax

  let(:rule) do
    {
      type: 'age',
      age_unknown: 'warn',
      denied: [{ newer_than: 3 }, { newer_than: 5, purl_type: 'pypi' }, { newer_than: 7, purl_type: 'maven' }],
      exceptions: [{ purl: 'pkg:npm/my-internal-lib' }]
    }
  end

  def expect_errors_to_include(expected_error)
    expect(validation_result["errors"].pluck("error")).to include expected_error
  end

  specify { expect(validation_result["valid"]).to be true }

  context 'without exceptions' do
    before do
      rule.delete(:exceptions)
    end

    specify { expect(validation_result["valid"]).to be true }
  end

  context 'with an accepted age_unknown' do
    where(:age_unknown) { %w[allow warn block] }

    with_them do
      before do
        rule[:age_unknown] = age_unknown
      end

      specify { expect(validation_result["valid"]).to be true }
    end
  end

  context 'with a rejected age_unknown' do
    where(:case_name, :age_unknown) do
      'an unknown action'   | 'ignore'
      'an uppercase action' | 'WARN'
      'a blank string'      | ''
      'a boolean'           | true
      'a null'              | nil
    end

    with_them do
      before do
        rule[:age_unknown] = age_unknown
      end

      specify { expect(validation_result["valid"]).to be false }
    end
  end

  context 'without age_unknown' do
    before do
      rule.delete(:age_unknown)
    end

    specify { expect(validation_result["valid"]).to be true }
  end

  context 'with age_unknown on another rule type' do
    where(:case_name, :other_rule) do
      'a license rule'         | { type: 'license', denied: [{ name: 'MIT License' }] }
      'a malicious rule'       | { type: 'malicious', denied: [{ is_malicious: true }] }
      'a risk_severity rule'   | { type: 'risk_severity', denied: [{ severity: 'critical', threshold: 0 }] }
      'a package_version rule' | { type: 'package_version', denied: [{ name: 'lodash', version: '4.17.20' }] }
    end

    with_them do
      context 'when the rule has no age_unknown' do
        let(:rule) { other_rule }

        specify { expect(validation_result["valid"]).to be true }
      end

      context 'when the rule has age_unknown' do
        let(:rule) { other_rule.merge(age_unknown: 'warn') }

        specify { expect(validation_result["valid"]).to be false }
      end
    end
  end

  context 'with an accepted denied array' do
    every_purl_type = %w[maven npm pypi gem composer conan golang nuget cargo swift pub]
      .map { |purl_type| { newer_than: 7, purl_type: purl_type } }

    where(:case_name, :denied) do
      'a default entry only'             | [{ newer_than: 3 }]
      'one package type only'            | [{ newer_than: 3, purl_type: 'npm' }]
      'the minimum age'                  | [{ newer_than: 1 }]
      'the maximum age'                  | [{ newer_than: 365 }]
      'the same age for two entries'     | [{ newer_than: 3 }, { newer_than: 3, purl_type: 'npm' }]
      'a default and every package type' | [{ newer_than: 3 }, *every_purl_type]
    end

    with_them do
      before do
        rule[:denied] = denied
      end

      specify { expect(validation_result["valid"]).to be true }
    end
  end

  context 'with a rejected denied array' do
    where(:case_name, :denied) do
      'two default entries'              | [{ newer_than: 3 }, { newer_than: 5 }]
      'the same entry twice'             | [{ newer_than: 3, purl_type: 'npm' }, { newer_than: 3, purl_type: 'npm' }]
      'an age of zero'                   | [{ newer_than: 0 }]
      'a negative age'                   | [{ newer_than: -1 }]
      'an age over one year'             | [{ newer_than: 366 }]
      'a string age'                     | [{ newer_than: '3' }]
      'a fractional age'                 | [{ newer_than: 1.5 }]
      'an unknown package type'          | [{ newer_than: 3, purl_type: 'docker' }]
      'an uppercase package type'        | [{ newer_than: 3, purl_type: 'NPM' }]
      'a list in purl_type'              | [{ newer_than: 3, purl_type: %w[npm pypi] }]
      'a purl_types list'                | [{ newer_than: 3, purl_types: %w[npm pypi] }]
      'the old value and interval shape' | [{ value: 3, interval: 'day' }]
      'an older_than entry'              | [{ older_than: 30 }]
      'a license entry'                  | [{ name: 'MIT License' }]
      'an additional property'           | [{ newer_than: 3, reason: 'Too new' }]
      'a string instead of an object'    | ['3']
      'an empty array'                   | []
    end

    with_them do
      before do
        rule[:denied] = denied
      end

      specify { expect(validation_result["valid"]).to be false }
    end
  end

  context 'with the same package type twice' do
    where(:purl_type) { %w[maven npm pypi gem composer conan golang nuget cargo swift pub] }

    with_them do
      before do
        rule[:denied] = [{ newer_than: 3, purl_type: purl_type }, { newer_than: 5, purl_type: purl_type }]
      end

      specify 'is invalid', :aggregate_failures do
        expect(validation_result["valid"]).to be false
        expect_errors_to_include("number of array items at `#{denied_pointer.delete_suffix('/0')}` " \
          "matching `contains` schema is greater than: 1")
      end
    end
  end

  context 'with a missing newer_than' do
    before do
      rule[:denied] = [{ purl_type: 'npm' }]
    end

    specify 'is invalid', :aggregate_failures do
      expect(validation_result["valid"]).to be false
      expect_errors_to_include("object at `#{denied_pointer}` is missing required properties: newer_than")
    end
  end

  context 'with an age over one year' do
    before do
      rule[:denied] = [{ newer_than: 366 }]
    end

    specify 'is invalid', :aggregate_failures do
      expect(validation_result["valid"]).to be false
      expect_errors_to_include("number at `#{denied_pointer}/newer_than` is greater than: 365")
    end
  end

  context 'with allowed instead of denied' do
    before do
      rule[:allowed] = rule.delete(:denied)
    end

    specify { expect(validation_result["valid"]).to be false }
  end

  context 'with both denied and allowed' do
    before do
      rule[:allowed] = rule[:denied]
    end

    specify { expect(validation_result["valid"]).to be false }
  end

  context 'with neither denied nor allowed' do
    before do
      rule.delete(:denied)
    end

    specify { expect(validation_result["valid"]).to be false }
  end
end
