# frozen_string_literal: true

require 'cgi/escape'
require 'fileutils'
require 'simplecov'

# Writes the Cobertura report as coverage-<n>.xml files that each stay under
# GitLab's limit of 10 MiB per Cobertura file. It builds the XML as strings,
# because for this project simplecov-cobertura's REXML document took about 30s,
# and splitting its output took another 20s.
class SplitCoberturaFormatter
  MAX_CLASSES_SIZE = 9 * 1024 * 1024
  DOCTYPE = '<!DOCTYPE coverage SYSTEM "http://cobertura.sourceforge.net/xml/coverage-04.dtd">'

  def self.report_paths(dir)
    Dir.glob(File.join(dir, 'coverage-*.xml'))
  end

  def initialize(root: SimpleCov.root, output_dir: SimpleCov.coverage_path)
    @root = root
    @output_dir = output_dir
  end

  def format(result)
    @branches = SimpleCov.branch_coverage?
    FileUtils.mkdir_p(@output_dir)
    FileUtils.rm_f(self.class.report_paths(@output_dir))

    paths = begin
      write_files(result)
    rescue StandardError
      # A partial report would pass merge-simplecov's check while missing coverage.
      FileUtils.rm_f(self.class.report_paths(@output_dir))
      raise
    end

    puts "Cobertura report generated in #{paths.size} file(s) in #{@output_dir}."
    puts "Line Coverage: #{result.covered_percent.round(2)}% (#{result.covered_lines} / #{result.total_lines})"
    return unless @branches

    puts "Branch Coverage: #{result.coverage_statistics[:branch].percent.round(2)}% " \
      "(#{result.covered_branches} / #{result.total_branches})"
  end

  private

  def write_files(result)
    header = header(result)
    paths = []
    packages = {}
    size = 0

    groups(result).each do |name, files|
      files.each do |file|
        xml = class_xml(file)

        if size > 0 && size + xml.bytesize > MAX_CLASSES_SIZE
          paths << write_file(paths.size, header, packages)
          packages = {}
          size = 0
        end

        (packages[name] ||= [package_start(name, files)]) << xml
        size += xml.bytesize
      end
    end

    paths << write_file(paths.size, header, packages)
  end

  def write_file(index, header, packages)
    path = File.join(@output_dir, "coverage-#{index}.xml")

    File.open(path, 'w') do |io|
      io << header
      packages.each_value do |parts|
        parts.each { |part| io << part }
        io << "</classes>\n</package>\n"
      end
      io << "</packages>\n</coverage>\n"
    end

    path
  end

  def groups(result)
    groups = result.groups.empty? ? { File.basename(@root) => result.files } : result.groups
    groups.reject { |_name, files| files.empty? }
  end

  def header(result)
    lines = %(lines-covered="#{result.covered_lines}" lines-valid="#{result.total_lines}")

    <<~XML
      <?xml version="1.0"?>
      #{DOCTYPE}
      <coverage #{rate_attributes(result)} #{lines} complexity="0" version="0" timestamp="#{Time.now.to_i}">
      <sources>
      <source>#{escape(@root)}</source>
      </sources>
      <packages>
    XML
  end

  def package_start(name, files)
    %(<package name="#{escape(name)}" #{rate_attributes(files)} complexity="0">\n<classes>\n)
  end

  def class_xml(file)
    filename = escape(file.filename.delete_prefix("#{@root}/"))
    xml = %(<class name="#{filename}" filename="#{filename}" #{rate_attributes(file)} complexity="0">\n)
    xml << "<methods/>\n<lines>\n"
    branches = @branches ? branches_by_line(file) : {}

    file.lines.each do |line|
      next unless line.covered? || line.missed?

      xml << %(<line number="#{line.line_number}" hits="#{line.coverage}")
      xml << branch_attributes(branches[line.line_number]) if @branches
      xml << "/>\n"
    end

    xml << "</lines>\n</class>\n"
  end

  # @note Counts the branches of each condition on the line where it starts. The keys are
  #   `[type, id, start_line, ...]`, as arrays, or as strings when loaded from a resultset.
  def branches_by_line(file)
    file.coverage_data.fetch('branches', {}).each_with_object({}) do |(condition, branches), by_line|
      _type, _id, line = SimpleCov::SourceFile::RubyDataParser.call(condition)
      counts = by_line[line] ||= [0, 0]
      branches.each_value do |hits|
        counts[0] += 1
        counts[1] += 1 if hits.to_i > 0
      end
    end
  end

  def branch_attributes(counts)
    return ' branch="false"' unless counts

    total, covered = counts
    %( branch="true" condition-coverage="#{covered * 100 / total}% (#{covered}/#{total})")
  end

  def rate_attributes(coverage)
    stats = coverage.coverage_statistics
    attributes = %(line-rate="#{rate(stats[:line])}")
    attributes += %( branch-rate="#{rate(stats[:branch])}") if @branches
    attributes
  end

  def rate(statistics)
    (statistics.percent / 100).round(4).to_s
  end

  def escape(value)
    CGI.escapeHTML(value.to_s)
  end
end
