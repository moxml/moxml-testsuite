#!/usr/bin/env ruby
# frozen_string_literal: true

# Independent structural validation of the untrusted-document attack
# corpus. Gem-free (plain `ruby`, no bundle): the implementation is NOT
# loaded.
#
#   1. The dataset validates against schema/attack-corpus.schema.json
#      via the fail-closed subset engine.
#   2. Contract invariants: the untrusted profile defaults; unique ids;
#      every reject row names a known reason code and has no expectation
#      block; every allow row has no reason code; policy overrides only
#      use the three model knobs with sane values.
#   3. Coverage: the required attack kinds are present; the dataset is
#      non-empty.
#   4. Language independence: no implementation class names or engine
#      identifiers in the data.
#
# Usage: ruby tools/validate_attack_corpus.rb
# Exits nonzero on any violation.

require "json"
require_relative "json_schema_subset"

REPO = File.expand_path("..", __dir__)
DATA = File.join(REPO, "tests", "attack-corpus.json")
SCHEMA = File.join(REPO, "schema", "attack-corpus.schema.json")

REASON_CODES = %w[
  doctype_forbidden external_entity entity_limit depth_limit
  invalid_encoding undefined_entity unbound_prefix duplicate_attribute
  namespace_violation
].freeze

REQUIRED_KINDS = %w[
  billion_laughs quadratic_blowup xxe parameter_entity dtd_attlist_bomb
  deep_nesting huge_attribute_count huge_text malformed_encoding
  namespace_confusion xinclude
].freeze

PROFILE_DEFAULTS = {
  "allow_doctype" => false,
  "max_entity_expansion" => 1_048_576,
  "max_depth" => 256,
}.freeze

failures = 0

def fail_check(message, failures)
  puts "FAIL: #{message}"
  failures + 1
end

raw = File.read(DATA)
begin
  dataset = JSON.parse(raw)
rescue JSON::ParserError => e
  puts "FATAL: the dataset is not valid JSON: #{e.message[0, 120]}"
  exit 1
end

schema = JSON.parse(File.read(SCHEMA))
JsonSchemaSubset.validate(schema, dataset).each do |error|
  failures = fail_check(error, failures)
end

profile = dataset["profile"]
if profile.is_a?(Hash)
  PROFILE_DEFAULTS.each do |key, expected|
    next if profile[key] == expected

    failures = fail_check(
      "profile.#{key} is #{profile[key].inspect}, expected #{expected.inspect}",
      failures,
    )
  end
end

cases = dataset["cases"]
unless cases.is_a?(Array) && !cases.empty?
  puts "FATAL: an empty dataset can never look like a pass"
  exit 1
end

ids = cases.map { |test_case| test_case["id"] }
ids.tally.each do |id, count|
  next if count == 1

  failures = fail_check("duplicate id #{id.inspect}", failures)
end

cases.each do |test_case|
  id = test_case["id"]
  input = test_case["input"] || test_case["input_hex"].to_s

  if test_case["decision"] == "reject"
    reason = test_case["reason"]
    unless REASON_CODES.include?(reason)
      failures = fail_check("#{id}: unknown reason #{reason.inspect}", failures)
    end
    if test_case.key?("expect")
      failures = fail_check("#{id}: reject row must not carry expect", failures)
    end
  elsif test_case["decision"] == "allow"
    unless test_case["reason"].nil?
      failures = fail_check("#{id}: allow row must not carry a reason", failures)
    end
  end

  if test_case["policy"].is_a?(Hash)
    test_case["policy"].each do |key, value|
      next if key == "allow_doctype" && [true, false].include?(value)
      next if %w[max_entity_expansion max_depth].include?(key) &&
        value.is_a?(Integer) && value >= 0

      failures = fail_check("#{id}: invalid policy override #{key}=#{value.inspect}", failures)
    end
  end

  if input.empty?
    failures = fail_check("#{id}: empty input", failures)
  end
end

kinds = cases.map { |test_case| test_case["kind"] }.uniq
missing_kinds = REQUIRED_KINDS - kinds
unless missing_kinds.empty?
  failures = fail_check("missing required attack kinds: #{missing_kinds.join(', ')}", failures)
end

if raw.match?(/Moxml::|Leptris|nokogiri|Nokogiri|rexml|libxml|quick-xml/i)
  failures = fail_check(
    "implementation class names or engine identifiers in the data", failures
  )
end

if failures.zero?
  puts "ATTACK CORPUS VALIDATION PASS (#{cases.length} cases, #{kinds.length} kinds)"
else
  puts "ATTACK CORPUS VALIDATION FAIL (#{failures} violations)"
  exit 1
end
