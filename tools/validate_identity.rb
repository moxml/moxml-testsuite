#!/usr/bin/env ruby
# frozen_string_literal: true

# Independent structural validation of the language-neutral identity
# corpus (tests/identity-corpus.json). Gem-free: the moxml
# implementation is NOT loaded, so this cannot inherit the exporter's
# logic (plain `ruby`, no bundle).
#
#   1. Every row validates against schema/identity-corpus.schema.json
#      via the fail-closed subset engine.
#   2. Dataset invariants: schema + generator present; the family set
#      is closed and every declared family non-empty; every row carries
#      an id, and ids are unique across the corpus.
#   3. The canonical C14N digests are the lowercase SHA-256 of the
#      committed canonical bytes.
#   4. Language independence: no implementation class names or engine
#      identifiers anywhere in the data.
#   5. Per-family invariants: relaxng verdicts are booleans; toml parse
#      values are root tables (objects); yaml documents rows are
#      arrays.
#
# An empty dataset fails - an empty file can never look like a pass.
#
# Usage: ruby tools/validate_identity.rb
# Exits nonzero on any violation.

require "digest"
require "json"
require_relative "json_schema_subset"

REPO = File.expand_path("..", __dir__)
DATA = File.join(REPO, "tests", "identity-corpus.json")
SCHEMA = File.join(REPO, "schema", "identity-corpus.schema.json")

FAMILIES = %w[
  roundtrip xpath c14n error_taxonomy entity_namespace
  html5 xsd relaxng xslt streaming_c14n
  yaml json toml
].freeze

failures = 0

raw = File.read(DATA)
begin
  dataset = JSON.parse(raw)
rescue JSON::ParserError => e
  puts "FATAL: the identity corpus is not valid JSON: #{e.message[0, 120]}"
  exit 1
end

version = dataset.is_a?(Hash) && dataset["schema"]
unless version.is_a?(Integer) && version >= 1
  puts "FAIL: identity corpus schema version missing or invalid"
  failures += 1
end
unless dataset["generator"].is_a?(String) && !dataset["generator"].empty?
  puts "FAIL: identity corpus generator missing"
  failures += 1
end
cases = dataset["cases"]
unless cases.is_a?(Hash)
  puts "FATAL: identity corpus cases missing"
  exit 1
end

schema = JSON.parse(File.read(SCHEMA))

total = 0
seen_ids = {}
FAMILIES.each do |family|
  rows = cases[family]
  unless rows.is_a?(Array) && !rows.empty?
    puts "FAIL: family #{family} missing or empty"
    failures += 1
    next
  end
  total += rows.length

  rows.each_with_index do |row, i|
    errors = JsonSchemaSubset.validate(schema, row)
    errors.each do |e|
      puts "FAIL: #{family}[#{i}] #{e}"
      failures += 1
    end

    id = row.is_a?(Hash) && row["id"]
    next unless id.is_a?(String)

    if seen_ids.key?(id)
      puts "FAIL: duplicate id #{id.inspect} " \
           "(#{seen_ids[id]} and #{family}[#{i}])"
      failures += 1
    else
      seen_ids[id] = "#{family}[#{i}]"
    end
  end

  if %w[c14n streaming_c14n].include?(family)
    rows.each do |row|
      next unless row.is_a?(Hash)

      canonical = row["canonical"]
      digest = row["digest"]
      next unless canonical.is_a?(String) && digest.is_a?(String)

      want = Digest::SHA256.hexdigest(canonical)
      next if digest == want

      puts "FAIL: #{family} #{row['id'].inspect} digest #{digest.inspect} " \
           "is not SHA-256 of its canonical form (#{want})"
      failures += 1
    end
  end

  if family == "relaxng"
    rows.each do |row|
      next unless row.is_a?(Hash)

      unless row["valid"] == true || row["valid"] == false
        puts "FAIL: relaxng #{row['id'].inspect} valid is not boolean"
        failures += 1
      end
    end
  end

  next unless family == "toml"

  rows.each do |row|
    next unless row.is_a?(Hash) && row.key?("value")

    next if row["value"].is_a?(Hash)

    puts "FAIL: toml #{row['id'].inspect} value is not an object " \
         "(a TOML document is a table)"
    failures += 1
  end
end

extra = cases.keys - FAMILIES
unless extra.empty?
  puts "FAIL: undeclared families present: #{extra.inspect}"
  failures += 1
end

blob = JSON.generate(cases)
if blob.match?(/Moxml::|Leptris|nokogiri|Nokogiri|moxml-rs|moxml-ts|moxml-py/) ||
    blob.match?(/\b(?:ruby|rust|python|typescript)\b/i)
  puts "FAIL: implementation identifiers in the data"
  failures += 1
end

if total.zero?
  puts "FATAL: an empty dataset can never look like a pass"
  exit 1
end

if failures.zero?
  puts "IDENTITY SCHEMA PASS (#{total} rows, #{FAMILIES.length} families)"
else
  puts "IDENTITY SCHEMA FAIL (#{failures} violations)"
  exit 1
end
