# frozen_string_literal: true

require "rexml/document"

module Reports
  # Pinned representative subset of the W3C XSLT 3.0 test suite
  # (w3c/xslt30-test). Covers the self-contained `tests/insn/choose`
  # and `tests/insn/element` test sets: each case has a single source
  # document (file or inline CDATA), a single stylesheet file, and an
  # `assert-xml` expected result. Cases requiring additional stylesheet
  # parameters, packages, serialization options, error codes or
  # non-XML assertions are outside this subset (tracked in not_wired).
  module Xslt
    TEST_SETS = %w[
      tests/insn/choose/_choose-test-set.xml
      tests/insn/element/_element-test-set.xml
    ].freeze
    XSLT_TEST_NS = "http://www.w3.org/2012/10/xslt-test-catalog"

    module_function

    def manifest(suite_dir)
      tests = []
      TEST_SETS.each do |rel|
        path = File.join(suite_dir, rel)
        next unless File.file?(path)

        doc = REXML::Document.new(File.read(path))
        root = doc.root
        base = File.dirname(path)
        environments = {}
        root.elements.each do |env|
          next unless env.name == "environment" && env.attributes["name"]

          environments[env.attributes["name"]] = environment(env, base)
        end

        root.elements.each do |tc|
          next unless tc.name == "test-case"

          test = tc.elements.find { |e| e.name == "test" }
          result = tc.elements.find { |e| e.name == "result" }
          next if test.nil? || result.nil?
          next unless result.elements.to_a.length == 1

          assertion = result.elements[1]
          next unless assertion.name == "assert-xml"

          stylesheets = test.elements.select { |e| e.name == "stylesheet" }
          next unless stylesheets.length == 1 && stylesheets.first.attributes["file"]

          env_el = tc.elements.find { |e| e.name == "environment" }
          env = if env_el && env_el.attributes["ref"]
                  environments[env_el.attributes["ref"]]
                elsif env_el
                  environment(env_el, base)
                end
          next if env.nil? || env[:kind] == :unsupported

          name = tc.attributes["name"] || "case-#{tests.length + 1}"
          category = File.basename(File.dirname(rel))
          stylesheet = File.expand_path(stylesheets.first.attributes["file"], base)
          expected_file = assertion.attributes["file"]
          expected = if expected_file
                       path = File.expand_path(expected_file, base)
                       File.file?(path) ? File.read(path) : nil
                     else
                       element_text(assertion)
                     end
          source_path = env[:file] ? File.expand_path(env[:file], base) : nil
          tests << {
            "id" => "#{category}:#{name}",
            "category" => category,
            "stylesheet" => stylesheet,
            "source_path" => source_path,
            "source_xml" => env[:content],
            "expectation" => "assert-xml",
            "expected" => expected.to_s,
            "exists" => File.file?(stylesheet) &&
              (source_path.nil? || File.file?(source_path)) &&
              !expected.to_s.strip.empty?
          }
        end
      end

      duplicates = tests.map { |t| t["id"] }.tally.select { |_, c| c > 1 }
      unless duplicates.empty?
        raise "xslt duplicate test ids: #{duplicates.keys.first(5).join(", ")}"
      end

      tests.sort_by { |test| test["id"] }
    end

    def info(entry, tests)
      {
        "title" => entry["title"],
        "version" => entry["version"],
        "source_url" => entry["url"],
        "sha256" => entry["sha256"],
        "status" => "wired",
        "total" => tests.length,
        "categories" => tests.group_by { |t| t["category"] }
                             .transform_values(&:length),
        "selection" => "all single-stylesheet assert-xml cases in tests/insn/choose and tests/insn/element"
      }
    end

    def environment(element, base)
      params = element.elements.to_a.select { |e| e.name == "param" }
      return { kind: :unsupported } unless params.empty?

      sources = element.elements.to_a.select { |e| e.name == "source" }
      inline_sources = sources.select { |s| s.attributes["file"].nil? }
      file_sources = sources.select { |s| s.attributes["file"] }
      return { kind: :unsupported } unless sources.length == 1
      return { kind: :unsupported } unless inline_sources.empty? != file_sources.empty?

      if file_sources.any?
        { kind: :file, file: file_sources.first.attributes["file"] }
      else
        content = inline_sources.first.elements.find { |e| e.name == "content" }
        return { kind: :unsupported } if content.nil?

        { kind: :inline, content: element_text(content), base: base }
      end
    end

    # Collect all descendant text (including CDATA) of an element.
    def element_text(element)
      out = +""
      element.children.each do |child|
        if child.is_a?(REXML::Text) || child.is_a?(REXML::CData)
          out << child.value
        elsif child.is_a?(REXML::Element)
          out << element_text(child)
        end
      end
      out
    end
  end
end
