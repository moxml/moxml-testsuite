#!/usr/bin/env ruby
# frozen_string_literal: true

# Runs the RELAX NG test corpus against moxml-ruby's RELAX NG face.
#
# Usage: ruby reports/runners/ruby_relaxng.rb <manifest.json> <out.json>
#
# Each manifest group is one RELAX NG schema with its instance
# documents; the instance's expected verdict is valid, invalid, or
# schema_error (the schema itself must be rejected at compile time).

require "json"

moxml_path = ENV["MOXML_PATH"]
if moxml_path && Dir.exist?(File.join(moxml_path, "lib"))
  $LOAD_PATH.unshift(File.join(moxml_path, "lib"))
end
require "moxml"

def truncate(text, max = 240)
  text = text.to_s
  text.length > max ? "#{text[0, max]}..." : text
end

def engines_runtime
  Gem.loaded_specs
    .slice("leptris", "yeptris", "teptris", "canon")
    .transform_values { |spec| spec.version.to_s }
end

def row(id, status, bucket = nil, reason = nil)
  entry = { "id" => id, "status" => status }
  entry["bucket"] = bucket if bucket
  entry["reason"] = truncate(reason) if reason
  entry
end

def compile_schema(context, group)
  return [nil, "schema file not found"] unless group["schema_exists"]

  begin
    [context.relaxng_file(group.fetch("schema_path")), nil]
  rescue StandardError => e
    [nil, "#{e.class}: #{e.message}"]
  end
end

def validate_instance(context, schema, instance)
  begin
    document = context.parse(File.binread(instance["path"]))
  rescue StandardError => e
    return row(instance["id"], "fail", "instance parse error", "#{e.class}: #{e.message}")
  end

  begin
    errors = schema.validate(document)
  rescue StandardError => e
    return row(instance["id"], "fail", "validation error", "#{e.class}: #{e.message}")
  end

  actual_valid = errors.empty?
  expected_valid = instance["expected"] == "valid"
  return row(instance["id"], "pass") if actual_valid == expected_valid

  if expected_valid
    row(instance["id"], "fail", "expected valid, rejected", errors.first)
  else
    row(instance["id"], "fail", "expected invalid, accepted", "accepted invalid instance")
  end
end

def run_group(context, group, results)
  schema, compile_error = compile_schema(context, group)

  group.fetch("instances").each do |instance|
    if !instance["exists"] || instance["path"].nil? || !File.file?(instance["path"])
      results << row(instance["id"], "missing", nil, "instance file not found")
      next
    end

    expected = instance["expected"]
    if expected.nil?
      results << row(instance["id"], "not_scored", nil, "no expected verdict in corpus")
      next
    end

    if expected == "schema_error"
      if compile_error
        results << row(instance["id"], "pass")
      else
        results << row(instance["id"], "fail", "schema unexpectedly compiled",
                       "schema compiled although the corpus expects rejection")
      end
      next
    end

    if compile_error
      results << row(instance["id"], "fail", "schema compile failed", compile_error)
      next
    end

    results << validate_instance(context, schema, instance)
  end
end

manifest_path, out_path = ARGV
abort "usage: ruby_relaxng.rb <manifest.json> <out.json>" unless manifest_path && out_path

manifest = JSON.parse(File.read(manifest_path))
context = Moxml.new
results = []
manifest.fetch("groups").each { |group| run_group(context, group, results) }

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
