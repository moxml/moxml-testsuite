#!/usr/bin/env ruby
# frozen_string_literal: true

# Runs the W3C C14N / Exclusive C14N / C14N 1.1 known-answer vectors
# against moxml-ruby's C14N face.
#
# Usage: ruby reports/runners/ruby_c14n.rb <manifest.json> <out.json>
#
# Each manifest test names its algorithm, comment handling, and (for
# subset vectors) the XPath expression with its namespace context and
# InclusiveNamespaces prefix list. The canonical form is compared
# byte-for-byte with the expected output.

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

def first_diff(expected, actual)
  want = expected.b
  got = actual.b
  limit = [want.bytesize, got.bytesize].min
  index = (0...limit).find { |i| want.getbyte(i) != got.getbyte(i) }
  if index
    "byte #{index}: expected #{want.byteslice(index, 40).inspect}, " \
      "got #{got.byteslice(index, 40).inspect}"
  else
    "length differs: expected #{want.bytesize} byte(s), got #{got.bytesize} " \
      "byte(s); expected #{want.byteslice(limit, 40).inspect}, " \
      "got #{got.byteslice(limit, 40).inspect}"
  end
end

def canonicalize(context, test)
  # C14N known-answer vectors are fixture-scoped local files: resolve
  # their external DTD/entities relative to the vector path and apply
  # DTD attribute defaults (matching libxml2's test driver). Never used
  # for untrusted input.
  document = context.parse(
    File.binread(test["path"]),
    resolve_external: true,
    base_uri: test["path"],
  )
  document.apply_dtd_defaults! if document.respond_to?(:apply_dtd_defaults!)
  algorithm = test.fetch("algorithm").to_sym
  with_comments = test.fetch("with_comments")
  inclusive = Array(test["inclusive_namespaces"])
  expression = test["xpath"]
  if expression
    namespaces = test["namespaces"] || {}
    matched = document.xpath(expression, namespaces).to_a
    Moxml::C14n.canonicalize_subset(
      document, expression,
      nodes: matched,
      with_comments: with_comments,
      algorithm: algorithm,
      inclusive_namespaces: inclusive
    )
  else
    Moxml::C14n.canonicalize(
      document,
      with_comments: with_comments,
      algorithm: algorithm,
      inclusive_namespaces: inclusive
    )
  end
end

manifest_path, out_path = ARGV
abort "usage: ruby_c14n.rb <manifest.json> <out.json>" unless manifest_path && out_path

manifest = JSON.parse(File.read(manifest_path))
context = Moxml.new
results = manifest.fetch("tests").map do |test|
  path = test["path"]
  unless path && File.file?(path)
    next { "id" => test["id"], "status" => "missing", "reason" => "file not found" }
  end

  begin
    actual = canonicalize(context, test)
  rescue StandardError => e
    next {
      "id" => test["id"],
      "status" => "fail",
      "bucket" => test["xpath"] ? "subset evaluation error" : "canonicalization error",
      "reason" => truncate("#{e.class}: #{e.message}")
    }
  end

  expected = test.fetch("expected")
  if actual.b == expected.b
    { "id" => test["id"], "status" => "pass" }
  else
    {
      "id" => test["id"],
      "status" => "fail",
      "bucket" => "canonical form mismatch",
      "reason" => truncate(first_diff(expected, actual))
    }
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
