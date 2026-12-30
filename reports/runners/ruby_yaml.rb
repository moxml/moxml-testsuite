#!/usr/bin/env ruby
# frozen_string_literal: true

# Runs the yaml-test-suite (data variant) against the Ruby YAML lane.
#
# Usage: ruby reports/runners/ruby_yaml.rb <manifest.json> <out.json>
#
# The Ruby lane drives the yeptris-ruby engine binding (the engine
# behind moxml's YAML model) with the YAML 1.2 core schema. A valid
# document must parse and, where the data variant carries `in.json`,
# its data model must equal the expected JSON documents; an invalid
# document (empty `error` file) must be rejected.

require "json"
require "date"

moxml_path = ENV["MOXML_PATH"]
if moxml_path && Dir.exist?(File.join(moxml_path, "lib"))
  $LOAD_PATH.unshift(File.join(moxml_path, "lib"))
end
require "moxml"

begin
  require "yeptris"
rescue LoadError => e
  warn "unavailable: yeptris gem is not installed (#{e.message})"
  exit 3
end

class Unrepresentable < StandardError; end

def truncate(text, max = 240)
  text = text.to_s
  text.length > max ? "#{text[0, max]}..." : text
end

def engines_runtime
  Gem.loaded_specs
    .slice("leptris", "yeptris", "teptris", "canon")
    .transform_values { |spec| spec.version.to_s }
end

def core_value(node)
  node = node.alias_target while node.kind == :alias
  case node.kind
  when :mapping
    node.each_pair.each_with_object({}) do |(key_node, value_node), hash|
      key = core_value(key_node)
      raise Unrepresentable, "non-string mapping key" unless key.is_a?(String)

      hash[key] = core_value(value_node)
    end
  when :sequence
    node.map { |item| core_value(item) }
  when :scalar
    scalar_value(node)
  else
    raise Unrepresentable, "unsupported YAML node kind #{node.kind.inspect}"
  end
end

def scalar_value(node)
  case node.tag_id
  when :null then nil
  when :bool then %w[true True TRUE].include?(node.value)
  when :int
    Integer(node.value.delete("_"), exception: false) || node.value
  when :float then float_value(node.value)
  else node.value
  end
end

def float_value(text)
  squeezed = text.delete("_")
  case squeezed
  when ".inf", ".Inf", ".INF", "+.inf", "+.Inf", "+.INF" then Float::INFINITY
  when "-.inf", "-.Inf", "-.INF" then -Float::INFINITY
  when ".nan", ".NaN", ".NAN" then Float::NAN
  else Float(squeezed, exception: false) || text
  end
end

def json_equal?(left, right)
  if left.is_a?(Hash) && right.is_a?(Hash)
    left.keys.sort == right.keys.sort &&
      left.all? { |key, value| json_equal?(value, right[key]) }
  elsif left.is_a?(Array) && right.is_a?(Array)
    left.length == right.length &&
      left.zip(right).all? { |a, b| json_equal?(a, b) }
  elsif left.is_a?(Numeric) && right.is_a?(Numeric)
    if (left.is_a?(Float) && left.nan?) || (right.is_a?(Float) && right.nan?)
      return left.is_a?(Float) && right.is_a?(Float) && left.nan? && right.nan?
    end

    left == right
  else
    left.instance_of?(right.class) && left == right
  end
end

def parse_documents(input)
  doc = Yeptris::Document.parse(input, schema: :core_12)
  return [] if doc.nil?

  (0...doc.document_count).map { |index| doc.root(index) }
end

def run_valid(test)
  begin
    roots = parse_documents(File.binread(test["path"]))
  rescue StandardError => e
    return {
      "id" => test["id"],
      "status" => "fail",
      "bucket" => "valid rejected",
      "reason" => truncate("#{e.class}: #{e.message}")
    }
  end

  expected_documents = test["expected_documents"]
  return { "id" => test["id"], "status" => "pass" } if expected_documents.nil?

  begin
    actual = roots.map { |root| core_value(root) }
  rescue Unrepresentable => e
    return {
      "id" => test["id"],
      "status" => "fail",
      "bucket" => "unrepresentable value",
      "reason" => truncate(e.message)
    }
  end

  expected = expected_documents.map { |document| JSON.parse(document) }
  if actual.length != expected.length
    return {
      "id" => test["id"],
      "status" => "fail",
      "bucket" => "tree mismatch",
      "reason" => "expected #{expected.length} document(s), got #{actual.length}"
    }
  end

  expected.each_with_index do |document, index|
    next if json_equal?(document, actual[index])

    return {
      "id" => test["id"],
      "status" => "fail",
      "bucket" => "tree mismatch",
      "reason" => truncate("document #{index + 1} differs from in.json")
    }
  end

  { "id" => test["id"], "status" => "pass" }
end

def run_invalid(test)
  begin
    parse_documents(File.binread(test["path"]))
  rescue StandardError
    return { "id" => test["id"], "status" => "pass" }
  end

  {
    "id" => test["id"],
    "status" => "fail",
    "bucket" => "invalid accepted",
    "reason" => "accepted invalid YAML"
  }
end

manifest_path, out_path = ARGV
abort "usage: ruby_yaml.rb <manifest.json> <out.json>" unless manifest_path && out_path

manifest = JSON.parse(File.read(manifest_path))
results = manifest.fetch("tests").map do |test|
  path = test["path"]
  unless path && File.file?(path)
    next { "id" => test["id"], "status" => "missing", "reason" => "file not found" }
  end
  if test["kind"] == "valid"
    run_valid(test)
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
