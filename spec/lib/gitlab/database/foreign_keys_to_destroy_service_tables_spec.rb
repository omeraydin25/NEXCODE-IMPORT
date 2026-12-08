# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'foreign keys to tables with destroy services', feature_category: :database do
  let(:tables_to_services) { Gitlab::Database::TablesWithDestroyServices.tables_to_services }
  let(:todo_file_path) { 'spec/support/database/destroy_service_foreign_keys_todo.yml' }
  let(:todo_list) { YAML.safe_load_file(Rails.root.join(todo_file_path)) }

  it 'expects destroy services to handle new dependent records', :aggregate_failures do
    foreign_keys_to_guarded_tables.each do |foreign_key|
      to_table = foreign_key.referenced_table_name
      entry = todo_entry_for(foreign_key)
      services = tables_to_services[to_table]
      next unless services_loadable?(services)

      handled = handled_by_all_services?(services, foreign_key.constrained_table_name)

      if todo_list[to_table]&.include?(entry)
        expect(handled).to be(false),
          "#{services.join(' and ')} now handles `#{foreign_key.constrained_table_name}`. " \
            "Remove #{entry} from #{todo_file_path}."
        next
      end

      expect(handled).to be(true), failure_message(foreign_key, services)
    end
  end

  it 'does not keep stale entries in the todo list', :aggregate_failures do
    current_entries = foreign_keys_to_guarded_tables.group_by(&:referenced_table_name)
      .transform_values { |fks| fks.map { |fk| todo_entry_for(fk) } }

    todo_list.each do |to_table, entries|
      # Tables owned by EE-only destroy services are not guarded on FOSS, so
      # their entries can only be verified on EE pipelines.
      next unless tables_to_services.key?(to_table)

      entries.each do |entry|
        expect(current_entries[to_table]).to include(entry),
          "The foreign key `#{entry}` referencing `#{to_table}` no longer exists. " \
            "Remove its entry from #{todo_file_path}."
      end
    end
  end

  it 'does not keep stale handles_removal_of declarations', :aggregate_failures do
    services_to_tables.each do |service_name, owned_tables|
      service_class = service_name.safe_constantize
      next unless service_class.respond_to?(:own_removal_handlers)

      constrained_tables = foreign_keys_to_guarded_tables
        .select { |fk| owned_tables.include?(fk.referenced_table_name) }
        .map(&:constrained_table_name)

      # Own declarations only: inherited ones are validated against the class
      # that declared them, not against every subclass's owned tables.
      service_class.own_removal_handlers.each_key do |declared_table|
        expect(constrained_tables).to include(declared_table),
          "#{service_name} declares `handles_removal_of :#{declared_table}`, but no foreign key from " \
            "`#{declared_table}` references #{owned_tables.join(' or ')} anymore. Remove the stale " \
            "declaration."
      end
    end
  end

  # EE modules define several of the methods and associations named by CE declarations.
  it 'names a removal handler that exists for every handles_removal_of declaration', :aggregate_failures,
    if: Gitlab.ee? do
    services_to_tables.each do |service_name, owned_tables|
      service_class = service_name.safe_constantize
      next unless service_class.respond_to?(:own_removal_handlers)

      service_class.own_removal_handlers.each do |table, by|
        if by == :dependent
          expect(dependent_association?(owned_tables, table)).to be(true),
            "#{service_name} declares `handles_removal_of :#{table}, by: :dependent`, but no model of " \
              "#{owned_tables.join(' or ')} has an association to `#{table}` with a `dependent:` option."
        else
          expect(service_class.method_defined?(by) || service_class.private_method_defined?(by)).to be(true),
            "#{service_name} declares `handles_removal_of :#{table}, by: :#{by}`, but has no method `#{by}`."
        end
      end
    end
  end

  it 'runs the handles_removal_of shared example for every service that declares a table', :aggregate_failures,
    if: Gitlab.ee? do
    shared_example = 'a service that removes its handles_removal_of rows'

    services_to_tables.each_key do |service_name|
      service_class = service_name.safe_constantize
      next if service_class.try(:own_removal_handlers).blank?

      spec_files = spec_files_for(service_class)
      expect(spec_files.any? { |file| File.exist?(file) && File.read(file).include?(shared_example) }).to be(true),
        "#{service_name} declares `handles_removal_of`. Add " \
          "`it_behaves_like '#{shared_example}'`, defining `removal_service` and `removal_parent`, " \
          "to one of #{spec_files.join(', ')}."
    end
  end

  def services_to_tables
    tables_to_services.each_with_object({}) do |(table, services), map|
      services.each { |service| (map[service] ||= []) << table }
    end
  end

  def foreign_keys_to_guarded_tables
    @foreign_keys_to_guarded_tables ||= Gitlab::Database::PostgresForeignKey
      .not_inherited
      .by_referenced_table_name(tables_to_services.keys)
  end

  def dependent_association?(owner_tables, table)
    owner_tables.flat_map { |owner| Gitlab::Database::Dictionary.any_entry(owner)&.classes.to_a }.any? do |name|
      model = name.safe_constantize
      next false unless model.respond_to?(:reflect_on_all_associations)

      model.reflect_on_all_associations.any? do |association|
        association.options[:dependent] && association.klass.table_name == table
      rescue NameError
        false
      end
    end
  end

  # The service's own spec files, CE and EE.
  def spec_files_for(service_class)
    path, = Object.const_source_location(service_class.name)
    relative = Pathname(path).relative_path_from(Rails.root).to_s.sub(%r{\A(ee/)?app/}, '').sub(/\.rb\z/, '_spec.rb')
    namespaced = relative.sub(%r{\Aservices/}, 'services/ee/')

    ["spec/#{relative}", "ee/spec/#{relative}", "ee/spec/#{namespaced}"].uniq
  end

  def todo_entry_for(foreign_key)
    "#{foreign_key.constrained_table_name}.#{Array(foreign_key.constrained_columns).join(',')}"
  end

  # FOSS pipelines remove `ee/`, so EE-only destroy services cannot be
  # constantized there. Their foreign keys are verified on EE pipelines.
  def services_loadable?(services)
    Gitlab.ee? || services.all?(&:safe_constantize)
  end

  # Every owning service can delete rows of the referenced table
  # independently, so each of them must handle the dependent records.
  def handled_by_all_services?(services, constrained_table)
    services.all? do |service_name|
      service_class = service_name.safe_constantize
      next false unless service_class

      service_class.respond_to?(:removal_handlers) && service_class.removal_handlers.key?(constrained_table)
    end
  end

  def failure_message(foreign_key, services)
    entry = todo_entry_for(foreign_key)
    to_table = foreign_key.referenced_table_name
    service = services.join(' and ')

    "Foreign key `#{foreign_key.name}` (#{entry}) references `#{to_table}`, whose records are deleted " \
      "through #{service}. Record how the dependent records are removed. If each of these services " \
      "deletes or nullifies them itself, add `include Gitlab::HandlesRemovalOf` and " \
      "`handles_removal_of :#{foreign_key.constrained_table_name}, by: :method_that_removes_them` to each " \
      "of them, or `by: :dependent` for a `dependent:` option on the association. If the cascade is the " \
      "intended cleanup, add #{entry} under #{to_table} in #{todo_file_path} with a comment explaining why."
  end
end
