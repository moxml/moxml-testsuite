#!/usr/bin/env ruby
# frozen_string_literal: true

# Runs html5lib tree-construction tests against moxml-ruby's HTML face.
#
# Usage: ruby reports/runners/ruby_html5lib.rb <manifest.json> <out.json>
#
# Set MOXML_PATH to a moxml-ruby checkout to load it instead of the
# installed gem.

require "json"

moxml_path = ENV["MOXML_PATH"]
if moxml_path && Dir.exist?(File.join(moxml_path, "lib"))
  $LOAD_PATH.unshift(File.join(moxml_path, "lib"))
end
require "moxml"

NAMESPACE_PREFIXES = {
  "http://www.w3.org/1999/xhtml" => "html",
  "http://www.w3.org/2000/svg" => "svg",
  "http://www.w3.org/1998/Math/MathML" => "math",
  "http://www.w3.org/1999/xlink" => "xlink",
  "http://www.w3.org/XML/1998/namespace" => "xml",
  "http://www.w3.org/2000/xmlns/" => "xmlns"
}.freeze

# moxml-ruby's fragment face accepts :body and the table contexts only.
SUPPORTED_FRAGMENT_CONTEXTS = %w[
  body table tbody thead tfoot tr td th caption colgroup
].freeze

def namespace_prefix(namespace)
  return nil if namespace.nil?

  uri = namespace.respond_to?(:uri) ? namespace.uri : namespace.to_s
  NAMESPACE_PREFIXES[uri]
end

def serialize_node(node, level, out)
  pad = " " * level
  case node.node_type
  when :doctype
    name = node.name.to_s
    external = node.external_id
    system = node.system_id
    line = if external || system
             "<!DOCTYPE #{name} \"#{external}\" \"#{system}\">"
           else
             "<!DOCTYPE #{name}>"
           end
    out << line
  when :element
    prefix = namespace_prefix(node.namespace)
    tag = prefix ? "#{prefix} #{node.name}" : node.name.to_s
    out << "#{pad}<#{tag}>"
    attributes = node.attributes.map do |attr|
      attr_prefix = namespace_prefix(attr.namespace)
      attr_name = if attr_prefix
                    "#{attr_prefix} #{attr.name}"
                  else
                    attr.qualified_name.to_s
                  end
      [attr_name, attr.value.to_s]
    end
    attributes.sort.each do |attr_name, value|
      out << "#{" " * (level + 2)}#{attr_name}=\"#{value}\""
    end
    node.children.each { |child| serialize_node(child, level + 2, out) }
  when :text, :cdata
    out << "#{pad}\"#{node.text}\""
  when :comment
    out << "#{pad}<!-- #{node.text} -->"
  when :processing_instruction
    out << "#{pad}<!-- #{node.text} -->"
  else
    out << "#{pad}\"#{node.text}\""
  end
end

def first_diff(expected, actual)
  expected_lines = expected.split("\n", -1)
  actual_lines = actual.split("\n", -1)
  count = [expected_lines.length, actual_lines.length].max
  (0...count).each do |index|
    want = expected_lines[index]
    got = actual_lines[index]
    next if want == got

    line = "line #{index + 1}: expected #{want.inspect}, got #{got.inspect}"
    return line.length > 300 ? "#{line[0, 300]}..." : line
  end
  "trees differ in trailing whitespace"
end

manifest_path, out_path = ARGV
abort "usage: ruby_html5lib.rb <manifest.json> <out.json>" unless manifest_path && out_path

manifest = JSON.parse(File.read(manifest_path))
context = Moxml.new
results = manifest.fetch("tests").map do |test|
  if test["script_on"]
    next {
      "id" => test["id"],
      "status" => "unsupported",
      "reason" => "script-on (the HTML face exposes no scripting flag)"
    }
  end

  fragment_context = test["fragment"]
  if fragment_context
    if fragment_context.include?(" ")
      next {
        "id" => test["id"],
        "status" => "unsupported",
        "reason" => "foreign fragment context #{fragment_context.inspect} " \
                  "(fragment API takes one tag name)"
      }
    end
    unless SUPPORTED_FRAGMENT_CONTEXTS.include?(fragment_context)
      next {
        "id" => test["id"],
        "status" => "unsupported",
        "reason" => "fragment context #{fragment_context.inspect} " \
                  "(moxml-ruby fragment API supports body + table contexts)"
      }
    end
  end

  out = []
  begin
    if fragment_context
      fragment = context.parse_html_fragment(
        test["data"], context_tag: fragment_context.to_sym
      )
      fragment.children.each { |node| serialize_node(node, 0, out) }
    else
      document = context.parse_html(test["data"])
      document.children.each { |node| serialize_node(node, 0, out) }
    end
  rescue StandardError => e
    reason = "parse error: #{e.class}: #{e.message}"
    reason = "#{reason[0, 240]}..." if reason.length > 240
    next {
      "id" => test["id"],
      "status" => "fail",
      "reason" => reason
    }
  end

  actual = out.join("\n")
  if actual == test["expected"]
    { "id" => test["id"], "status" => "pass" }
  else
    {
      "id" => test["id"],
      "status" => "fail",
      "first_diff" => first_diff(test["expected"], actual)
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
      "engines" => Gem.loaded_specs
        .slice("leptris", "yeptris", "teptris", "canon")
        .transform_values { |spec| spec.version.to_s }
    }
  },
  "results" => results
}

File.write(out_path, "#{JSON.pretty_generate(payload)}\n")
