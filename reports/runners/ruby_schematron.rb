#!/usr/bin/env ruby
# frozen_string_literal: true

# Runs the ISO Schematron XSpec-derived conformance manifest against
# moxml-ruby's native Schematron validator.
#
# Usage: ruby ruby_schematron.rb <manifest.json> <out.json>
#
# Set MOXML_PATH to a moxml-ruby checkout to load it instead of the
# installed gem.

require "json"

moxml_path = ENV["MOXML_PATH"]
if moxml_path && Dir.exist?(File.join(moxml_path, "lib"))
  $LOAD_PATH.unshift(File.join(moxml_path, "lib"))
end
require "moxml"

unless defined?(Moxml::Schematron)
  warn "unavailable: moxml-ruby #{Moxml::VERSION} has no native Schematron face"
  exit 3
end

def truncate(text, max = 240)
  text = text.to_s
  text.length > max ? "#{text[0, max]}..." : text
end

def row(id, status, reason = nil)
  entry = { "id" => id, "status" => status }
  entry["reason"] = truncate(reason) if reason
  entry
end

manifest_path, out_path = ARGV
abort "usage: ruby_schematron.rb <manifest.json> <out.json>" unless manifest_path && out_path

manifest = JSON.parse(File.read(manifest_path))
context = Moxml.new
schema_cache = {}
document_cache = {}
results = manifest.fetch("tests").map do |test|
  unless test["exists"]
    next row(test["id"], "missing", "fixture file not found")
  end

  begin
    schema = schema_cache[test["schema"]] ||= context.schematron_file(test["schema"])
    document = document_cache[test["document"]] ||=
      context.parse(File.binread(test["document"]))
    findings = schema.validate(document)
    failed_ids = findings.select { |f| f.kind == :failed_assert }.map { |f| f.id.to_s }
    report_ids = findings.select { |f| f.kind == :successful_report }.map { |f| f.id.to_s }
    id = test["finding_id"].to_s
    found = case test["expectation"]
            when "assert", "report" then
              (test["expectation"] == "assert" ? failed_ids : report_ids).include?(id)
            when "not-assert", "not-report" then
              !(test["expectation"] == "not-assert" ? failed_ids : report_ids).include?(id)
            else
              raise "unknown expectation #{test['expectation'].inspect}"
            end
    if found
      row(test["id"], "pass")
    else
      observed = {
        "failed_assert" => failed_ids,
        "successful_report" => report_ids
      }.to_json
      row(test["id"], "fail",
          "expected #{test['expectation']} #{id}; observed #{observed}")
    end
  rescue StandardError => e
    row(test["id"], "fail", "#{e.class}: #{e.message}")
  end
end

payload = {
  "implementation" => {
    "name" => "moxml-ruby",
    "version" => Moxml::VERSION,
    "runtime" => {
      "ruby" => RUBY_VERSION,
      "adapter" => Moxml::Config.default.adapter_name.to_s,
      "engines" => Gem.loaded_specs
        .slice("leptris", "yeptris", "teptris", "canon")
        .transform_values { |spec| spec.version.to_s }
    }
  },
  "results" => results
}

File.write(out_path, "#{JSON.pretty_generate(payload)}\n")
