#!/usr/bin/env ruby
# frozen_string_literal: true

# Runs the W3C XML Schema Test Suite (XSD 1.0 test sets) manifest
# against moxml-ruby's XSD face.
#
# Usage: ruby reports/runners/ruby_xsd.rb <manifest.json> <out.json>
#
# Set MOXML_PATH to a moxml-ruby checkout to load it instead of the
# installed gem.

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

def row(id, kind, status, reason = nil)
  entry = { "id" => id, "kind" => kind, "status" => status }
  entry["reason"] = truncate(reason) if reason
  entry
end

def error_text(errors)
  first = errors.first
  return "" if first.nil?

  first.respond_to?(:message) ? first.message.to_s : first.to_s
end

def compile_schema(context, paths, schema_version = "1.0")
  kwargs = schema_version == "1.1" ? { schema_version: "1.1" } : {}
  if paths.length == 1
    context.xsd_file(paths[0], **kwargs)
  else
    context.xsd_set(*paths, **kwargs)
  end
end

manifest_path, out_path = ARGV
abort "usage: ruby_xsd.rb <manifest.json> <out.json>" unless manifest_path && out_path

manifest = JSON.parse(File.read(manifest_path))
schema_version = manifest["schema_version"] || "1.0"
if schema_version == "1.1" && ENV["MOXML_XSD11_ENABLE_GC"] != "1"
  # Workaround for leptris/leptris#2630: GC finalizers calling
  # leptris_xsd_free abort after compiling a sequence of XSD 1.1 schemas.
  # The runner is a short-lived process; the caller can re-enable GC via
  # MOXML_XSD11_ENABLE_GC=1 once the engine fix lands.
  GC.disable
end
context = Moxml.new
results = []

manifest.fetch("groups").each do |group|
  schema_test = group["schema_test"]
  if schema_test.nil?
    group.fetch("instances").each do |instance|
      results << row(instance["id"], "instance", "not_scored", "no schemaTest in group")
    end
    next
  end

  expected = schema_test["expected"]
  paths = schema_test["paths"]
  if !schema_test["exists"] || paths.empty? || !paths.all? { |path| path && File.file?(path) }
    results << row(schema_test["id"], "schema", "missing", "schema document not found")
    group.fetch("instances").each do |instance|
      results << row(instance["id"], "instance", "missing", "schema document not found")
    end
    next
  end

  if expected.nil?
    results << row(schema_test["id"], "schema", "not_scored", "no XSD #{schema_version} expectation in catalog")
    group.fetch("instances").each do |instance|
      results << row(instance["id"], "instance", "not_scored", "schema expectation not applicable")
    end
    next
  end

  if expected == "invalid"
    begin
      compile_schema(context, paths, schema_version)
      results << row(schema_test["id"], "schema", "fail", "schema unexpectedly accepted")
    rescue StandardError
      results << row(schema_test["id"], "schema", "pass")
    end
    group.fetch("instances").each do |instance|
      results << row(
        instance["id"], "instance", "not_applicable",
        "schema expected invalid under XSD #{schema_version}"
      )
    end
    next
  end

  begin
    schema = compile_schema(context, paths, schema_version)
    results << row(schema_test["id"], "schema", "pass")
  rescue StandardError => e
    reason = "schema compile failed: #{e.class}: #{e.message}"
    results << row(schema_test["id"], "schema", "fail", reason)
    group.fetch("instances").each do |instance|
      path = instance["path"]
      if !instance["exists"] || path.nil? || !File.file?(path)
        results << row(instance["id"], "instance", "missing", "instance document not found")
      else
        results << row(instance["id"], "instance", "fail", reason)
      end
    end
    next
  end

  group.fetch("instances").each do |instance|
    path = instance["path"]
    if path.nil?
      results << row(instance["id"], "instance", "missing", "no path in catalog")
      next
    end
    if !instance["exists"] || !File.file?(path)
      results << row(instance["id"], "instance", "missing", "instance document not found")
      next
    end
    if instance["expected"].nil?
      results << row(instance["id"], "instance", "not_scored", "no XSD #{schema_version} expectation in catalog")
      next
    end

    begin
      document = context.parse(File.binread(path))
      errors = schema.validate(document)
      actual_valid = errors.empty?
      expected_valid = instance["expected"] == "valid"
      if actual_valid == expected_valid
        results << row(instance["id"], "instance", "pass")
      elsif expected_valid
        results << row(
          instance["id"], "instance", "fail",
          "expected valid, got invalid: #{error_text(errors)}"
        )
      else
        results << row(instance["id"], "instance", "fail", "expected invalid, got valid")
      end
    rescue StandardError => e
      results << row(instance["id"], "instance", "fail", "instance error: #{e.class}: #{e.message}")
    end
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
if schema_version == "1.1" && ENV["MOXML_XSD11_ENABLE_GC"] != "1"
  # Skip Ruby's at-exit finalizers while leptris/leptris#2630 is open.
  STDOUT.flush
  STDERR.flush
  exit!(0)
end
