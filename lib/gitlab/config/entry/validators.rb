# frozen_string_literal: true

module Gitlab
  module Config
    module Entry
      module Validators
        class AllowedKeysValidator < ActiveModel::EachValidator
          def validate_each(record, attribute, value)
            allowed_keys = Array(options[:in]).map(&:to_s)
            unknown_keys = value.try(:keys).to_a.map(&:to_s) - allowed_keys

            return unless unknown_keys.any?

            record.errors.add(attribute, "contains unknown keys: " +
                                          unknown_keys.join(', '))
          end
        end

        class DisallowedKeysValidator < ActiveModel::EachValidator
          def validate_each(record, attribute, value)
            value = value.try(:compact) if options[:ignore_nil]
            present_keys = value.try(:keys).to_a & options[:in]

            return unless present_keys.any?

            message = options[:message] || "contains disallowed keys"
            message += ": #{present_keys.join(', ')}"

            record.errors.add(attribute, message)
          end
        end

        class RequiredKeysValidator < ActiveModel::EachValidator
          def validate_each(record, attribute, value)
            present_keys = options[:in] - value.try(:keys).to_a

            return unless present_keys.any?

            record.errors.add(attribute, "missing required keys: " +
              present_keys.join(', '))
          end
        end

        class OnlyOneOfKeysValidator < ActiveModel::EachValidator
          def validate_each(record, attribute, value)
            present_keys = value.try(:keys).to_a

            return if options[:in].one? { |key| present_keys.include?(key) }

            record.errors.add(attribute, "must use exactly one of these keys: " +
              options[:in].join(', '))
          end
        end

        class MutuallyExclusiveKeysValidator < ActiveModel::EachValidator
          def validate_each(record, attribute, value)
            mutually_exclusive_keys = value.try(:keys).to_a & options[:in]

            return unless mutually_exclusive_keys.length > 1

            record.errors.add(attribute, "these keys cannot be used together: #{mutually_exclusive_keys.join(', ')}")
          end
        end

        class AllowedValuesValidator < ActiveModel::EachValidator
          def validate_each(record, attribute, value)
            record.errors.add(attribute, "unknown value: #{value}") unless options[:in].include?(value.to_s)
          end
        end

        class AllowedArrayValuesValidator < ActiveModel::EachValidator
          def validate_each(record, attribute, value)
            return unless value.is_a?(Array)

            unknown_values = value - options[:in]
            return if unknown_values.empty?

            record.errors.add(attribute, "contains unknown values: " +
                                          unknown_values.join(', '))
          end
        end

        class ArrayOfStringsValidator < ActiveModel::EachValidator
          def self.validate(values)
            values.is_a?(Array) && values.all? { |value| StringValidator.validate(value) }
          end

          def validate_each(record, attribute, value)
            valid = self.class.validate(value)

            record.errors.add(attribute, 'should be an array of strings') unless valid

            return unless valid && options[:with]
            return if value.all? { |v| v =~ options[:with] }

            message = options[:message] || 'contains elements that do not match the format'
            record.errors.add(attribute, message)
          end
        end

        class ArrayOfHashesValidator < ActiveModel::EachValidator
          def validate_each(record, attribute, value)
            record.errors.add(attribute, 'should be an array of hashes') unless validate_array_of_hashes(value)
          end

          private

          def validate_array_of_hashes(value)
            value.is_a?(Array) && value.all?(Hash)
          end
        end

        class NestedArrayOfHashesOrArraysValidator < ArrayOfHashesValidator
          include NestedArrayHelpers

          def validate_each(record, attribute, value)
            max_level = options.fetch(:max_level, 1)

            return if validate_nested_array(value, max_level) { |item| validate_hash(item) }

            record.errors.add(attribute, 'should be an array containing hashes and arrays of hashes')
          end

          private

          def validate_hash(value)
            value.is_a?(Hash)
          end
        end

        class ArrayOrStringValidator < ActiveModel::EachValidator
          def validate_each(record, attribute, value)
            return if value.is_a?(Array) || value.is_a?(String)

            record.errors.add(attribute, 'should be an array or a string')
          end
        end

        class BooleanValidator < ActiveModel::EachValidator
          def self.validate(value)
            value.in?([true, false])
          end

          def validate_each(record, attribute, value)
            record.errors.add(attribute, 'should be a boolean value') unless self.class.validate(value)
          end
        end

        class DurationValidator < ActiveModel::EachValidator
          def initialize(options)
            @parsed_duration_validator = ParsedDurationValidator.new(options.dup)

            super
          end

          def validate_each(record, attribute, value)
            return @parsed_duration_validator.validate_each(record, attribute, value) if parse_once_enabled?
            return if options[:variable] && contains_variable?(value)

            record.errors.add(attribute, 'should be a duration') unless validate_duration(value, options[:parser])

            return unless options[:limit]
            return if validate_duration_limit(value, options[:limit])

            record.errors.add(attribute, 'should not exceed the limit')
          end

          def contains_variable?(value)
            ExpandVariables::VARIABLES_REGEXP.match?(value.to_s)
          end

          private

          def parse_once_enabled?
            Gitlab::SafeRequestStore.fetch(:ci_config_duration_validator_parse_once) do
              ::Feature.enabled?(:ci_config_duration_validator_parse_once, :instance)
            end
          end

          def validate_duration(value, parser = nil)
            return false unless value.is_a?(String)

            if parser && parser.respond_to?(:validate_duration)
              parser.validate_duration(value)
            else
              ChronicDuration.parse(value)
            end
          rescue ChronicDuration::DurationParseError
            false
          end

          def validate_duration_limit(value, limit)
            return false unless value.is_a?(String)

            parsed_value = ChronicDuration.parse(value)
            parsed_limit = ChronicDuration.parse(limit)

            return false if parsed_value.nil? || parsed_limit.nil?

            parsed_value.second.from_now < parsed_limit.second.from_now
          rescue ChronicDuration::DurationParseError
            false
          end
        end

        class ParsedDurationValidator < ActiveModel::EachValidator
          module ChronicDurationParser
            def self.validate_duration(value)
              ChronicDuration.parse(value)
            end
          end

          def initialize(options)
            super

            @parser = options.fetch(:parser, ChronicDurationParser)
            @parsed_limit = parse_limit!(options[:limit]) if options[:limit]
          end

          def validate_each(record, attribute, value)
            return if options[:variable] && contains_variable?(value)

            parsed_value = begin
              parse_duration!(value)
            rescue ChronicDuration::DurationParseError
              record.errors.add(attribute, 'should be a duration')
              nil
            end

            return unless options[:limit]

            record.errors.add(attribute, 'should not exceed the limit') unless validate_duration_limit(parsed_value)
          end

          def contains_variable?(value)
            ExpandVariables::VARIABLES_REGEXP.match?(value.to_s)
          end

          private

          def validate_duration_limit(parsed_value)
            return false unless parsed_value.is_a?(Numeric)

            parsed_value.second.from_now < @parsed_limit.second.from_now
          end

          def parse_limit!(limit)
            parsed_limit = parse_duration!(limit)
            raise ChronicDuration::DurationParseError unless parsed_limit.is_a?(Numeric)

            parsed_limit
          rescue ChronicDuration::DurationParseError
            raise ArgumentError, "Invalid duration limit: #{limit.inspect}"
          end

          def parse_duration!(value)
            raise ChronicDuration::DurationParseError unless value.is_a?(String)

            @parser.validate_duration(value) ||
              raise(ChronicDuration::DurationParseError)
          end
        end

        class HashOrStringValidator < ActiveModel::EachValidator
          def validate_each(record, attribute, value)
            record.errors.add(attribute, 'should be a hash or a string') unless value.is_a?(Hash) || value.is_a?(String)
          end
        end

        class HashOrIntegerValidator < ActiveModel::EachValidator
          def validate_each(record, attribute, value)
            return if value.is_a?(Hash) || value.is_a?(Integer)

            record.errors.add(attribute, 'should be a hash or an integer')
          end
        end

        class HashOrBooleanValidator < ActiveModel::EachValidator
          def validate_each(record, attribute, value)
            return if value.is_a?(Hash) || BooleanValidator.validate(value)

            record.errors.add(attribute, 'should be a hash or a boolean value')
          end
        end

        class StringValidator < ActiveModel::EachValidator
          def self.validate(value)
            value.is_a?(String) || value.is_a?(Symbol)
          end

          def validate_each(record, attribute, value)
            record.errors.add(attribute, 'should be a string or symbol') unless self.class.validate(value)
          end
        end

        class KeyValidator < ActiveModel::EachValidator
          def validate_each(record, attribute, value)
            if StringValidator.validate(value)
              validate_path(record, attribute, value)
            else
              record.errors.add(attribute, 'should be a string or symbol')
            end
          end

          private

          def validate_path(record, attribute, value)
            path = CGI.unescape(value.to_s)

            if path.include?('/')
              record.errors.add(attribute, 'cannot contain the "/" character')
            elsif path == '.' || path == '..'
              record.errors.add(attribute, 'cannot be "." or ".."')
            end
          end
        end

        class ArrayOfIntegersOrIntegerValidator < ActiveModel::EachValidator
          def validate_each(record, attribute, value)
            return if validate_integer(value) || validate_array_of_integers(value)

            record.errors.add(attribute, 'should be an array of integers or an integer')
          end

          private

          def validate_integer(value)
            value.is_a?(Integer)
          end

          def validate_array_of_integers(values)
            values.is_a?(Array) && values.all? { |value| validate_integer(value) }
          end
        end

        class RegexpValidator < ActiveModel::EachValidator
          def validate_each(record, attribute, value)
            record.errors.add(attribute, 'must be a regular expression with re2 syntax') unless validate_regexp(value)
          end

          private

          def matches_syntax?(value)
            Gitlab::UntrustedRegexp::RubySyntax.matches_syntax?(value)
          end

          def validate_regexp(value)
            matches_syntax?(value) &&
              Gitlab::UntrustedRegexp::RubySyntax.valid?(value)
          end
        end

        class ArrayOfStringsOrRegexpsValidator < RegexpValidator
          def validate_each(record, attribute, value)
            record.errors.add(attribute, validation_message) unless validate_array_of_strings_or_regexps(value)
          end

          private

          def validation_message
            'should be an array of strings or regular expressions using re2 syntax'
          end

          def validate_array_of_strings_or_regexps(values)
            values.is_a?(Array) && values.all? { |value| validate_string_or_regexp(value) }
          end

          def validate_string_or_regexp(value)
            return false unless value.is_a?(String)
            return validate_regexp(value) if matches_syntax?(value)

            true
          end
        end

        class ArrayOfStringsOrStringValidator < RegexpValidator
          def validate_each(record, attribute, value)
            return if validate_array_of_strings_or_string(value)

            record.errors.add(attribute, 'should be an array of strings or a string')
          end

          private

          def validate_array_of_strings_or_string(values)
            ArrayOfStringsValidator.validate(values) || StringValidator.validate(values)
          end
        end

        class StringOrNestedArrayOfStringsValidator < ActiveModel::EachValidator
          include NestedArrayHelpers

          def validate_each(record, attribute, value)
            max_level = options.fetch(:max_level, 1)

            unless StringValidator.validate(value) ||
                validate_nested_array(value, max_level) { |item| StringValidator.validate(item) }
              record.errors.add(attribute, "should be a string or a nested array of strings up to #{max_level} levels deep")
            end
          end
        end

        class NestedArrayOfStringsValidator < ActiveModel::EachValidator
          include NestedArrayHelpers

          def validate_each(record, attribute, value)
            max_level = options.fetch(:max_level, 1)

            return if validate_nested_array(value, max_level) { |item| StringValidator.validate(item) }

            record.errors.add(attribute, "should be an array of strings or a nested array of strings up to #{max_level} levels deep")
          end
        end

        class TypeValidator < ActiveModel::EachValidator
          def validate_each(record, attribute, value)
            type = options[:with]
            raise unless type.is_a?(Class)

            return if value.is_a?(type)

            article = type.name.match?(/\A[aeiou]/i) ? 'an' : 'a'
            message = options[:message] || "should be #{article} #{type.name.downcase}"
            record.errors.add(attribute, message)
          end
        end

        class VariablesValidator < ActiveModel::EachValidator
          def validate_each(record, attribute, value)
            if options[:array_values]
              validate_key_array_values(record, attribute, value)
            else
              validate_key_values(record, attribute, value)
            end
          end

          def validate_key_values(record, attribute, value)
            record.errors.add(attribute, 'should be a hash of key value pairs') unless validate_variables(value)
          end

          def validate_key_array_values(record, attribute, value)
            return if validate_array_value_variables(value)

            record.errors.add(attribute, 'should be a hash of key value pairs, value can be an array')
          end

          private

          def validate_variables(variables)
            variables.is_a?(Hash) && variables.flatten.all? { |value| AlphanumericValidator.validate(value) }
          end

          def validate_array_value_variables(variables)
            variables.is_a?(Hash) &&
              variables.keys.all? { |value| AlphanumericValidator.validate(value) } &&
              variables.values.all? { |v| !v.nil? } &&
              variables.values.flatten(1).all? { |value| validate_array_value(value) }
          end

          def validate_array_value(value)
            (options[:allow_hash_values] && value.is_a?(Hash)) || AlphanumericValidator.validate(value)
          end
        end

        class AlphanumericValidator < ActiveModel::EachValidator
          def self.validate(value)
            value.is_a?(String) || value.is_a?(Symbol) || value.is_a?(Integer)
          end

          def validate_each(record, attribute, value)
            record.errors.add(attribute, 'must be an alphanumeric string') unless self.class.validate(value)
          end
        end

        class ScalarValidator < ActiveModel::EachValidator
          def self.validate(value)
            value.is_a?(String) || value.is_a?(Symbol) || value.is_a?(Integer) ||
              value.is_a?(Float) || [true, false].include?(value)
          end

          def validate_each(record, attribute, value)
            record.errors.add(attribute, 'must be a scalar') unless self.class.validate(value)
          end
        end

        class ExpressionValidator < ActiveModel::EachValidator
          def validate_each(record, attribute, value)
            return if value.is_a?(String) && ::Gitlab::Ci::Pipeline::Expression::Statement.new(value).valid?

            record.errors.add(attribute, 'Invalid expression syntax')
          end
        end

        class PortNamePresentAndUniqueValidator < ActiveModel::EachValidator
          def validate_each(record, attribute, value)
            return unless value.is_a?(Array)

            ports_size = value.count
            return if ports_size <= 1

            named_ports = value.select { |e| e.is_a?(Hash) }.filter_map { |e| e[:name] }.map(&:downcase)

            if ports_size != named_ports.size
              record.errors.add(attribute, 'when there is more than one port, a unique name should be added')
            end

            record.errors.add(attribute, 'each port name must be different') if ports_size != named_ports.uniq.size
          end
        end

        class PortUniqueValidator < ActiveModel::EachValidator
          def validate_each(record, attribute, value)
            value = ports(value)
            return unless value.is_a?(Array)

            ports_size = value.count
            return if ports_size <= 1

            return unless transform_ports(value).size != ports_size

            record.errors.add(attribute, 'each port number can only be referenced once')
          end

          private

          def ports(current_data)
            current_data
          end

          def transform_ports(raw_ports)
            raw_ports.map do |port|
              case port
              when Integer
                port
              when Hash
                port[:number]
              end
            end.uniq
          end
        end

        class JobPortUniqueValidator < PortUniqueValidator
          private

          def ports(current_data)
            return unless current_data.is_a?(Hash)

            (image_ports(current_data) + services_ports(current_data)).compact
          end

          def image_ports(current_data)
            return [] unless current_data[:image].is_a?(Hash)

            current_data.dig(:image, :ports).to_a
          end

          def services_ports(current_data)
            current_data[:services].to_a.flat_map { |service| service.is_a?(Hash) ? service[:ports] : nil }
          end
        end

        class ServicesWithPortsAliasUniqueValidator < ActiveModel::EachValidator
          def validate_each(record, attribute, value)
            current_aliases = aliases(value)
            return if current_aliases.empty?

            return if aliases_unique?(current_aliases)

            record.errors.add(:config, 'alias must be unique in services with ports')
          end

          private

          def aliases(value)
            value.select { |s| s.is_a?(Hash) && s[:ports] }.pluck(:alias) # rubocop:disable CodeReuse/ActiveRecord
          end

          def aliases_unique?(aliases)
            aliases.size == aliases.uniq.size
          end
        end

        # Validates the `cache` keyword of CI includes: it is allowed only on
        # remote includes, and must be `true` or a duration of at least
        # MIN_DURATION.
        class IncludeCacheValidator < ActiveModel::EachValidator
          MIN_DURATION = 60 # seconds (1 minute)

          def validate_each(record, attribute, value)
            return if value.blank?

            validate_remote_include(record, attribute)
            validate_cache_value(record, attribute, value)
          end

          private

          def validate_remote_include(record, attribute)
            return if record.config.is_a?(Hash) && record.config[:remote].present?

            record.errors.add(:config, "#{attribute} can only be specified for remote includes")
          end

          def validate_cache_value(record, attribute, value)
            return if value == true

            unless value.is_a?(String)
              record.errors.add(:config, "#{attribute} must be a boolean or a duration string")
              return
            end

            validate_duration(record, attribute, value)
          end

          def validate_duration(record, attribute, value)
            unless Gitlab::Ci::Build::DurationParser.validate_duration(value)
              record.errors.add(:config, "#{attribute} contains an invalid duration")
              return
            end

            seconds = ChronicDuration.parse(value)

            return unless seconds < MIN_DURATION

            min_humanized = ChronicDuration.output(MIN_DURATION, format: :long)
            record.errors.add(:config, "#{attribute} duration must be at least #{min_humanized}")
          end
        end
      end
    end
  end
end
