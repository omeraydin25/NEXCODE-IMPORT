# frozen_string_literal: true

module Gitlab
  module Ci
    class Config
      module Yaml
        # Like `Psych.dump`, but the result can always be loaded back with `YAML.safe_load`
        # (see `Gitlab::Config::Loader::Yaml`).
        #
        # `Psych.dump` quotes a String only if an unrestricted scanner would load it back as
        # another type. An invalid date like `2026-02-30` can't be built into a `Date`, so it
        # is emitted unquoted, and `safe_load` then raises `Psych::DisallowedClass` for it.
        # Using the same restricted class loader as `safe_load` makes Psych quote those Strings.
        # The output for all other values is the same as `Psych.dump`.
        module Dumper
          class ScalarScanner < ::Psych::ScalarScanner
            # @note Returning a non-String makes Psych quote the scalar.
            def tokenize(string)
              super
            rescue ::Psych::DisallowedClass
              :disallowed
            end
          end

          def self.dump(object)
            class_loader = ::Psych::ClassLoader::Restricted.new(%w[Symbol], [])
            scanner = ScalarScanner.new(class_loader)
            visitor = ::Psych::Visitors::YAMLTree.new(::Psych::TreeBuilder.new, scanner, {})

            visitor << object
            visitor.tree.yaml
          end
        end
      end
    end
  end
end
