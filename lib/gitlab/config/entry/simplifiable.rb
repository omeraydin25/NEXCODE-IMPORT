# frozen_string_literal: true

module Gitlab
  module Config
    module Entry
      class Simplifiable < SimpleDelegator
        EntryStrategy = Struct.new(:name, :klass, :condition)

        attr_reader :subject

        def initialize(config, **metadata, &blk)
          raise ArgumentError, 'UndefinedStrategy not available!' unless self.class.const_defined?(:UnknownStrategy)

          strategy = self.class.strategies.find do |variant|
            variant.condition.call(config)
          end

          entry = self.class.entry_class(strategy)

          @subject = entry.new(config, **metadata, &blk)

          super(@subject)
        end

        def self.strategy(name, **opts)
          EntryStrategy.new(name, opts[:class], opts.fetch(:if)).tap do |strategy|
            strategies.append(strategy)
          end
        end

        def self.strategies
          @strategies ||= []
        end

        def self.entry_class(strategy)
          if strategy.present?
            strategy.klass || const_get(strategy.name, false)
          else
            self::UnknownStrategy
          end
        end

        def self.default; end
      end
    end
  end
end
