# frozen_string_literal: true

require "rexml/document"

module Reports
  # Pinned representative subset of the W3C QT3 XPath 3.1 test suite
  # (w3c/qt3tests). Each case is a self-contained function-library test
  # with a direct result assertion (assert-eq / assert-true /
  # assert-false / assert-string-value), no environment or source
  # document, and a plain XPath expression. Complex environment-,
  # variable-, schema- or error-code-dependent QT3 cases are outside
  # this subset and remain recorded in not_wired.
  module Qt3
    FILES = %w[
      boolean.xml true.xml false.xml not.xml string-length.xml
      contains.xml count.xml upper-case.xml lower-case.xml
      string-join.xml normalize-space.xml sum.xml round.xml abs.xml
      ceiling.xml floor.xml concat.xml
    ].freeze
    PER_FILE_LIMIT = 20
    ASSERTIONS = %w[
      assert-eq assert-true assert-false assert-string-value
    ].freeze
    XQT_NS = "http://www.w3.org/2010/09/qt-fots-catalog"

    module_function

    def manifest(suite_dir)
      tests = []
      FILES.each do |file|
        path = File.join(suite_dir, "fn", file)
        next unless File.file?(path)

        selected = []
        REXML::Document.new(File.read(path)).root.elements.each do |tc|
          break if selected.length >= PER_FILE_LIMIT
          next unless tc.name == "test-case"
          next if tc.elements.any? { |e| e.name == "environment" || e.name == "dependency" }

          test_el = tc.elements.find { |e| e.name == "test" }
          result_el = tc.elements.find { |e| e.name == "result" }
          next if test_el.nil? || result_el.nil?
          next unless result_el.elements.to_a.length == 1

          assertion = result_el.elements[1]
          kind = assertion.name
          next unless ASSERTIONS.include?(kind)

          expression = test_el.texts.map(&:value).join.strip
          next if expression.empty?

          test_name = tc.attributes["name"] || "case-#{selected.length + 1}"
          selected << {
            "id" => "#{file}:#{test_name}",
            "category" => File.basename(file, ".xml"),
            "expression" => expression,
            "expectation" => kind,
            "expected" => kind == "assert-eq" || kind == "assert-string-value" ?
              assertion.text.to_s.strip : nil,
            "exists" => true
          }
        end
        tests.concat(selected)
      end

      duplicates = tests.map { |t| t["id"] }.tally.select { |_, c| c > 1 }
      unless duplicates.empty?
        raise "qt3 duplicate test ids: #{duplicates.keys.first(5).join(", ")}"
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
        "expectations" => tests.group_by { |t| t["expectation"] }
                               .transform_values(&:length),
        "selection" => "first #{PER_FILE_LIMIT} self-contained direct-assertion cases per selected fn file; no environment/dependency"
      }
    end
  end
end
