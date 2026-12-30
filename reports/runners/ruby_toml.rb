#!/usr/bin/env ruby
# frozen_string_literal: true

# Runs the toml-test TOML 1.0 corpus against the Ruby TOML lane.
#
# Usage: ruby reports/runners/ruby_toml.rb <manifest.json> <out.json>
#
# The Ruby lane drives the teptris-ruby engine binding (the engine
# behind moxml's TOML model) in its strict TOML 1.0 grammar mode.
# Valid documents are compared semantically against the toml-test
# typed-JSON wire value; invalid documents must be rejected.

require "json"
require "date"

moxml_path = ENV["MOXML_PATH"]
if moxml_path && Dir.exist?(File.join(moxml_path, "lib"))
  $LOAD_PATH.unshift(File.join(moxml_path, "lib"))
end
require "moxml"

begin
  require "teptris"
rescue LoadError => e
  warn "unavailable: teptris gem is not installed (#{e.message})"
  exit 3
end

TYPES = %w[integer float bool string datetime datetime-local date-local time-local].freeze

def truncate(text, max = 240)
  text = text.to_s
  text.length > max ? "#{text[0, max]}..." : text
end

def engines_runtime
  Gem.loaded_specs
    .slice("leptris", "yeptris", "teptris", "canon")
    .transform_values { |spec| spec.version.to_s }
end

def fraction_text(time)
  nsec = time.nsec
  return "" if nsec.zero?

  millis = (nsec + 500_000) / 1_000_000
  millis = 999 if millis > 999
  format(".%03d", millis)
end

def local_datetime_text(time)
  format("%04d-%02d-%02dT%02d:%02d:%02d%s",
         time.year, time.month, time.day, time.hour, time.min, time.sec,
         fraction_text(time))
end

def offset_datetime_text(time)
  base = local_datetime_text(time)
  offset = time.utc_offset
  return "#{base}Z" if offset.zero?

  sign = offset.negative? ? "-" : "+"
  format("%s%s%02d:%02d", base, sign, offset.abs / 3600, (offset.abs % 3600) / 60)
end

def typed_value(value)
  case value
  when Hash
    value.each_with_object({}) { |(key, item), hash| hash[key] = typed_value(item) }
  when Array
    value.map { |item| typed_value(item) }
  when Integer
    { "type" => "integer", "value" => value.to_s }
  when Float
    { "type" => "float", "value" => float_text(value) }
  when true, false
    { "type" => "bool", "value" => value.to_s }
  when String
    { "type" => "string", "value" => value }
  when Time
    if value.zone.nil?
      { "type" => "datetime", "value" => offset_datetime_text(value) }
    else
      { "type" => "datetime-local", "value" => local_datetime_text(value) }
    end
  when Date
    { "type" => "date-local", "value" => value.strftime("%Y-%m-%d") }
  else
    raise ArgumentError, "unsupported TOML value class #{value.class}"
  end
end

def float_text(value)
  return "nan" if value.nan?
  return "inf" if value.infinite? == 1
  return "-inf" if value.infinite? == -1

  value.to_s
end

def parse_float(text)
  case text
  when "nan", "+nan", "-nan" then Float::NAN
  when "inf", "+inf" then Float::INFINITY
  when "-inf" then -Float::INFINITY
  else Float(text, exception: false)
  end
end

def float_equal?(left, right)
  return false if left.nil? || right.nil?
  return left.nan? && right.nan? if left.nan? || right.nan?
  return false unless left == right
  return true unless left.zero?

  [left].pack("G") == [right].pack("G")
end

def typed_scalar?(node)
  node.is_a?(Hash) && node.keys.sort == %w[type value] &&
    TYPES.include?(node["type"]) && node["value"].is_a?(String)
end

def scalar_equal?(actual, expected)
  type = expected["type"]
  # teptris-ruby materializes local times as their canonical string;
  # the type is erased, so compare the canonical text.
  if type == "time-local" && actual["type"] == "string"
    return actual["value"] == expected["value"]
  end
  return false unless actual["type"] == type

  left = actual["value"]
  right = expected["value"]
  case type
  when "integer"
    Integer(left, exception: false) == Integer(right, exception: false)
  when "float"
    float_equal?(parse_float(left), parse_float(right))
  when "datetime", "datetime-local", "date-local", "time-local"
    datetime_equal?(type, left, right)
  else
    left == right
  end
end

DATETIME_PATTERN = /\A(\d{4})-(\d{2})-(\d{2})[T ](\d{2}):(\d{2}):(\d{2})(?:\.(\d+))?(Z|[+-]\d{2}:\d{2})?\z/.freeze
DATE_PATTERN = /\A(\d{4})-(\d{2})-(\d{2})\z/.freeze
TIME_PATTERN = /\A(\d{2}):(\d{2}):(\d{2})(?:\.(\d+))?\z/.freeze

def fraction_seconds(digits)
  digits ? Rational("0.#{digits}") : 0
end

def offset_seconds(text)
  return 0 if text.nil? || text == "Z"

  sign = text.start_with?("-") ? -1 : 1
  sign * ((text[1, 2].to_i * 3600) + (text[4, 2].to_i * 60))
end

# toml-test compares datetimes semantically (its own comparator parses
# both sides and compares instants/fields), not as raw strings: the
# millisecond spelling ".6" and ".600" denote the same instant.
def datetime_equal?(type, left, right)
  case type
  when "datetime", "datetime-local"
    left_parts = datetime_parts(left)
    right_parts = datetime_parts(right)
    return false if left_parts.nil? || right_parts.nil?

    left_parts == right_parts
  when "date-local"
    Date.iso8601(left) == Date.iso8601(right)
  when "time-local"
    time_parts(left) == time_parts(right)
  else
    left == right
  end
rescue ArgumentError
  false
end

def datetime_parts(text)
  match = DATETIME_PATTERN.match(text.to_s.strip)
  return nil if match.nil?

  seconds = Time.utc(match[1].to_i, match[2].to_i, match[3].to_i,
                     match[4].to_i, match[5].to_i, match[6].to_i).to_i
  if match[8]
    seconds -= offset_seconds(match[8])
  end
  [seconds, fraction_seconds(match[7])]
end

def time_parts(text)
  match = TIME_PATTERN.match(text.to_s.strip)
  return nil if match.nil?

  [(match[1].to_i * 3600) + (match[2].to_i * 60) + match[3].to_i, fraction_seconds(match[4])]
end

def mismatch(actual, expected, path = "$")
  if typed_scalar?(expected)
    return nil if typed_scalar?(actual) && scalar_equal?(actual, expected)

    return "#{path}: expected #{expected["type"]} #{expected["value"].inspect}, " \
           "got #{actual.is_a?(Hash) ? "#{actual["type"]} #{actual["value"].inspect}" : actual.class}"
  end
  if expected.is_a?(Hash)
    return "#{path}: expected a table, got #{actual.class}" unless actual.is_a?(Hash)
    return "#{path}: expected a scalar, got a table" if typed_scalar?(actual)

    keys = (expected.keys | actual.keys).sort
    keys.each do |key|
      return "#{path}.#{key}: missing" unless actual.key?(key)
      return "#{path}.#{key}: unexpected" unless expected.key?(key)

      found = mismatch(actual[key], expected[key], "#{path}.#{key}")
      return found if found
    end
    return nil
  end
  if expected.is_a?(Array)
    unless actual.is_a?(Array)
      return "#{path}: expected an array, got #{actual.class}"
    end
    if actual.length != expected.length
      return "#{path}: expected #{expected.length} item(s), got #{actual.length}"
    end

    expected.each_with_index do |item, index|
      found = mismatch(actual[index], item, "#{path}[#{index}]")
      return found if found
    end
    return nil
  end
  "#{path}: unexpected expected value #{expected.inspect}"
end

def parse_document(input)
  Teptris::TOML.load(input, strict: :toml_1_0)
end

def run_valid(test, expected)
  begin
    parsed = parse_document(File.binread(test["path"]))
  rescue StandardError => e
    return {
      "id" => test["id"],
      "status" => "fail",
      "bucket" => "parse error",
      "reason" => truncate("#{e.class}: #{e.message}")
    }
  end

  begin
    actual = typed_value(parsed)
  rescue StandardError => e
    return {
      "id" => test["id"],
      "status" => "fail",
      "bucket" => "value conversion error",
      "reason" => truncate("#{e.class}: #{e.message}")
    }
  end

  found = mismatch(actual, expected)
  if found.nil?
    { "id" => test["id"], "status" => "pass" }
  else
    {
      "id" => test["id"],
      "status" => "fail",
      "bucket" => "value mismatch",
      "reason" => truncate(found)
    }
  end
end

def run_invalid(test)
  begin
    parse_document(File.binread(test["path"]))
  rescue StandardError
    return { "id" => test["id"], "status" => "pass" }
  end

  {
    "id" => test["id"],
    "status" => "fail",
    "bucket" => "invalid accepted",
    "reason" => "accepted invalid TOML"
  }
end

manifest_path, out_path = ARGV
abort "usage: ruby_toml.rb <manifest.json> <out.json>" unless manifest_path && out_path

manifest = JSON.parse(File.read(manifest_path))
results = manifest.fetch("tests").map do |test|
  path = test["path"]
  unless path && File.file?(path)
    next { "id" => test["id"], "status" => "missing", "reason" => "file not found" }
  end
  if test["kind"] == "valid"
    run_valid(test, JSON.parse(test.fetch("expected")))
  else
    run_invalid(test)
  end
end

payload = {
  "implementation" => {
    "name" => "moxml-ruby",
    "version" => Moxml::VERSION,
    "runtime" => {
      "ruby" => RUBY_VERSION,
      "adapter" => Moxml::Config.default.adapter_name.to_s,
      "engines" => engines_runtime
    }
  },
  "results" => results
}

File.write(out_path, "#{JSON.pretty_generate(payload)}\n")
