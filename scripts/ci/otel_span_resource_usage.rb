# frozen_string_literal: true

require 'json'
require_relative 'otel_span_disk_usage'
require_relative 'otel_span_network_usage'

# Measures the current cgroup, not exclusive command usage. Other processes in the same subtree contribute.
class OtelSpanResourceUsage
  PREFIX = 'gitlab.cicd.resource_usage.'
  MAX_BYTES = 32_768
  # OTLP int values are signed 64-bit; anything larger would invalidate the whole span payload.
  MAX_INT64 = OtelSpanDiskUsage::MAX_INT64
  MAX_ANCESTORS = 64
  EVENTS = %w[high max oom oom_kill].freeze
  IO_DEVICE_PATTERN = /\A[0-9]+:[0-9]+\z/
  IO_COUNTERS = %w[rbytes wbytes].freeze

  def initialize(
    cgroup_file: '/proc/self/cgroup', mountinfo_file: '/proc/self/mountinfo', disk: OtelSpanDiskUsage.new,
    network: OtelSpanNetworkUsage.new, network_enabled: false)
    @cgroup_file = cgroup_file
    @mountinfo_file = mountinfo_file
    @disk = disk
    @network = network
    @network_enabled = network_enabled
  end

  # @return [Hash{String => Object}] current-cgroup and project-filesystem snapshot, or {} if oversized
  def snapshot
    result = cgroup_snapshot
    disk = @disk.snapshot
    result['disk'] = disk unless disk.empty?
    if @network_enabled
      network = @network.snapshot
      result['network'] = network unless network.empty?
    end

    bound_snapshot(result)
  end

  # @param previous_json [String] start snapshot JSON
  # @return [Hash{String => Integer, Float, String}] deltas and boundary observations, or {} when invalid
  def attributes(previous_json)
    return {} if previous_json.to_s.bytesize > MAX_BYTES

    previous = JSON.parse(previous_json.to_s)
    current = snapshot
    return {} unless previous.is_a?(Hash)

    independent_attributes = @disk.attributes(previous['disk'], current['disk'])
    if @network_enabled
      network_attributes = @network.attributes(previous['network'], current['network'])
      independent_attributes = independent_attributes.merge(network_attributes)
    end

    return independent_attributes unless current['identity'] && previous['identity'] == current['identity']

    values = {}
    cpu = delta(previous['cpu_usage_usec'], current['cpu_usage_usec'])
    values['cpu_time_seconds'] = cpu / 1_000_000.0 if cpu
    add_memory(values, previous, 'start')
    add_memory(values, current, 'end')
    EVENTS.each do |event|
      value = delta(hash_value(previous, 'events')[event], hash_value(current, 'events')[event])
      values["memory_events_#{event}"] = value if value
    end
    add_io(values, previous['io'], current['io'])
    return independent_attributes if values.empty?

    values.merge('scope' => 'current_cgroup', 'source' => 'cgroup_v2')
      .transform_keys { |key| "#{PREFIX}#{key}" }
      .merge(independent_attributes)
  rescue JSON::ParserError, SystemCallError, IOError, ArgumentError
    {}
  end

  private

  def cgroup_snapshot
    directory, mountpoint = locate_cgroup
    return {} unless directory

    stat = File.stat(directory)
    result = {
      'identity' => [directory, stat.dev, stat.ino],
      'cpu_usage_usec' => counters(directory, 'cpu.stat')['usage_usec'],
      'memory_bytes' => number(directory, 'memory.current'),
      'memory_limit_bytes' => number(directory, 'memory.max'),
      'events' => counters(directory, 'memory.events'),
      'ancestors' => ancestor_memory(directory, mountpoint)
    }
    io = io_counters(directory)
    result['io'] = io if io
    bound_snapshot(result)
  rescue SystemCallError, IOError, ArgumentError
    {}
  end

  def bound_snapshot(result)
    return result if JSON.generate(result).bytesize <= MAX_BYTES
    return {} unless result.key?('io')

    result.delete('io')
    JSON.generate(result).bytesize <= MAX_BYTES ? result : {}
  end

  # The previous snapshot crosses a process boundary as JSON, so its nested values can have unexpected types.
  def hash_value(snapshot, key)
    value = snapshot[key]
    value.is_a?(Hash) ? value : {}
  end

  def ancestor_snapshots(snapshot)
    value = snapshot['ancestors']
    value.is_a?(Array) ? value.grep(Hash) : []
  end

  def locate_cgroup
    membership = read(@cgroup_file).lines.find { |line| line.start_with?('0::') }&.strip&.delete_prefix('0::')
    return unless membership&.start_with?('/')
    return if membership.split('/').include?('..')

    cgroup_mounts.each do |root, mountpoint|
      relative = relative_membership(membership, root)
      next unless relative

      directory = File.expand_path(relative, mountpoint)
      next if membership == '/' && root != '/' && !contains_process?(directory)

      return [directory, mountpoint] if File.directory?(directory)
    end

    nil
  end

  def relative_membership(membership, root)
    return '' if membership == '/'
    return unless root == '/' || membership == root || membership.start_with?("#{root}/")

    membership.delete_prefix(root).delete_prefix('/')
  end

  def contains_process?(directory)
    read(File.join(directory, 'cgroup.procs')).lines.any? { |line| line.strip == Process.pid.to_s }
  rescue SystemCallError, IOError
    false
  end

  def cgroup_mounts
    read(@mountinfo_file).lines.filter_map do |line|
      mount, filesystem = line.split(' - ', 2)
      next unless filesystem&.split&.first == 'cgroup2'

      fields = mount.split
      root, mountpoint = fields.values_at(3, 4).map { |value| unescape(value) }
      next unless root && mountpoint

      [root, mountpoint]
    end
  end

  def unescape(value)
    value&.gsub(/\\([0-7]{3})/) { Regexp.last_match(1).to_i(8).chr }
  end

  def read(path)
    # IO#read(length) returns nil at EOF, which is what an empty cgroup file produces.
    File.open(path) { |file| file.read(MAX_BYTES).to_s }
  end

  def read_bounded(path)
    text = File.open(path) { |file| file.read(MAX_BYTES + 1).to_s }
    return if text.bytesize > MAX_BYTES

    text
  end

  def io_counters(directory)
    text = read_bounded(File.join(directory, 'io.stat'))
    return unless text

    text.lines.each_with_object({}) do |line, devices|
      device, pair = parse_io_line(line)
      raise ArgumentError if devices.key?(device)

      devices[device] = pair
    end
  rescue SystemCallError, IOError, ArgumentError
    nil
  end

  def parse_io_line(line)
    device, *fields = line.split
    raise ArgumentError unless device&.match?(IO_DEVICE_PATTERN)

    values = parse_io_fields(fields)
    # The kernel can print a device or policy stats without nonzero read or write counters.
    return [device, [0, 0]] if values.empty?

    raise ArgumentError unless values.size == IO_COUNTERS.size

    [device, values.values_at(*IO_COUNTERS)]
  end

  def parse_io_fields(fields)
    fields.each_with_object({}) do |field, values|
      key, text = field.split('=', 2)
      raise ArgumentError unless key && text && !key.empty? && !text.empty?
      next unless IO_COUNTERS.include?(key)
      raise ArgumentError if values.key?(key) || !text.match?(/\A[0-9]+\z/)

      number = Integer(text, 10)
      raise ArgumentError unless valid_measurement?(number)

      values[key] = number
    end
  end

  def number(directory, filename)
    text = read(File.join(directory, filename)).strip
    Integer(text, 10) if text.match?(/\A[0-9]+\z/)
  rescue SystemCallError, IOError, ArgumentError
    nil
  end

  def counters(directory, filename)
    read(File.join(directory, filename)).lines.filter_map do |line|
      key, text = line.split
      [key, Integer(text, 10)] if text&.match?(/\A[0-9]+\z/)
    end.to_h
  rescue SystemCallError, IOError, ArgumentError
    {}
  end

  def ancestor_memory(directory, mountpoint)
    ancestors = []
    MAX_ANCESTORS.times do
      break if directory == mountpoint

      directory = File.dirname(directory)
      stat = File.stat(directory)
      ancestors << {
        'identity' => [directory, stat.dev, stat.ino],
        'memory_bytes' => number(directory, 'memory.current'),
        'memory_limit_bytes' => number(directory, 'memory.max')
      }
    end
    ancestors
  rescue SystemCallError, IOError
    ancestors
  end

  def valid_measurement?(value)
    value.is_a?(Integer) && value.between?(0, MAX_INT64)
  end

  def delta(previous, current)
    return unless valid_measurement?(previous) && valid_measurement?(current) && current >= previous

    current - previous
  end

  def headroom(snapshot)
    usage = snapshot['memory_bytes']
    limit = snapshot['memory_limit_bytes']
    return unless valid_measurement?(usage) && valid_measurement?(limit)

    [limit - usage, 0].max
  end

  def add_memory(values, snapshot, boundary)
    %w[memory_bytes memory_limit_bytes].each do |key|
      value = snapshot[key]
      values[key.sub('_bytes', "_#{boundary}_bytes")] = value if valid_measurement?(value)
    end
    own_headroom = headroom(snapshot)
    values["memory_headroom_#{boundary}_bytes"] = own_headroom if own_headroom
    ancestor_headrooms = ancestor_snapshots(snapshot).filter_map { |ancestor| headroom(ancestor) }
    return if ancestor_headrooms.empty?

    # Each ancestor's own usage includes competing descendants. Hidden ancestors are not observable here.
    values["memory_visible_ancestor_headroom_#{boundary}_bytes"] = ancestor_headrooms.min
  end

  def add_io(values, previous, current)
    return unless valid_io_snapshot?(previous) && valid_io_snapshot?(current)
    return unless (previous.keys - current.keys).empty?

    deltas = current.filter_map do |device, (current_read, current_write)|
      # A device whose stats first appear in the end snapshot starts at zero.
      previous_read, previous_write = previous.fetch(device, [0, 0])
      read_delta = delta(previous_read, current_read)
      write_delta = delta(previous_write, current_write)
      [read_delta, write_delta] if read_delta && write_delta
    end
    return unless deltas.size == current.size

    read_total = deltas.sum(&:first)
    write_total = deltas.sum(&:last)
    return unless valid_measurement?(read_total) && valid_measurement?(write_total)

    values['io_read_bytes'] = read_total
    values['io_write_bytes'] = write_total
  end

  def valid_io_snapshot?(snapshot)
    return false unless snapshot.is_a?(Hash)

    snapshot.all? do |device, pair|
      device.is_a?(String) && device.match?(IO_DEVICE_PATTERN) &&
        pair.is_a?(Array) && pair.size == 2 &&
        pair.all? { |value| valid_measurement?(value) }
    end
  end
end
