# frozen_string_literal: true

require "rexml/document"

module Reports
  # ISO Schematron conformance fixtures from the official
  # Schematron/schematron-test repository. The suite manifest is derived
  # from the repository's XSpec expectations:
  #
  #   <x:expect-assert id="U7"/>       -> one failed-assert finding U7 expected
  #   <x:expect-report id="U8"/>       -> one successful-report finding U8 expected
  #   <x:expect-not-assert id="U1"/>   -> failed-assert U1 must not occur
  #   <x:expect-not-report id="U2"/>   -> successful-report U2 must not occur
  #
  # Each expectation becomes one scored case, so the manifest pins the
  # upstream fixture (schema, context document, phase and expected
  # finding) rather than inventing answers.
  module Schematron
    XSPEC_NS = "http://www.jenitennison.com/xslt/xspec"

    EXPECTATIONS = {
      "expect-assert" => "assert",
      "expect-report" => "report",
      "expect-not-assert" => "not-assert",
      "expect-not-report" => "not-report"
    }.freeze

    module_function

    def manifest(suite_dir)
      tests = []
      Dir.glob(File.join(suite_dir, "**", "*.xspec")).sort.each do |xspec_path|
        doc = REXML::Document.new(File.read(xspec_path))
        root = doc.root
        schema_rel = root.attributes["schematron"]
        next if schema_rel.nil?

        base = File.dirname(xspec_path)
        schema_path = File.expand_path(schema_rel, base)
        context_rel = first_context_href(root)
        document_path = context_rel ? File.expand_path(context_rel, base) : nil
        category = File.basename(xspec_path, ".xspec")

        each_expectation(root) do |expectation, id|
          next if id.nil? || id.empty?

          tests << {
            "id" => "#{category}:#{id}",
            "category" => category,
            "schema" => schema_path,
            "document" => document_path,
            "expectation" => EXPECTATIONS.fetch(expectation.name),
            "finding_id" => id,
            "exists" => File.file?(schema_path) &&
              !document_path.nil? && File.file?(document_path)
          }
        end
      end

      duplicates = tests.map { |t| t["id"] }.tally.select { |_, c| c > 1 }
      unless duplicates.empty?
        raise "schematron duplicate test ids: #{duplicates.keys.first(5).join(", ")}"
      end

      tests.sort_by { |test| test["id"] }
    end

    def info(entry, tests)
      categories = tests.group_by { |test| test["category"] }
                       .transform_values(&:length)
      expectations = tests.group_by { |test| test["expectation"] }
                          .transform_values(&:length)
      {
        "title" => entry["title"],
        "version" => entry["version"],
        "source_url" => entry["url"],
        "sha256" => entry["sha256"],
        "status" => "wired",
        "total" => tests.length,
        "categories" => categories,
        "expectations" => expectations,
        "missing" => tests.count { |test| !test["exists"] }
      }
    end

    # XSpec contexts are normally declared on the enclosing scenario; we
    # support the fixture shape used by schematron-test (one context per
    # xspec file), walking in document order to find the first context.
    def first_context_href(root)
      root.elements.each("//*") do |el|
        return el.attributes["href"] if el.name == "context" && el.attributes["href"]
      end
      nil
    end

    def each_expectation(element, &block)
      element.elements.each do |child|
        yield(child, child.attributes["id"]) if EXPECTATIONS.key?(child.name)
        each_expectation(child, &block)
      end
    end
  end
end
