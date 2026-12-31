# frozen_string_literal: true

require_relative "xmlts"

module Reports
  # DTD validation conformance manifest derived from the pinned W3C
  # XMLTS invalid corpus: these documents are well-formed but must fail
  # DTD validation (matching moxml's `xmllint --valid` parity scope for
  # the xmlts invalid tests). Applicability follows the XMLTS
  # edition/namespace metadata (legacy XML 1.0 editions and NAMESPACE=no
  # tests are excluded because the runtimes are namespace-aware XML 1.0
  # 5th ed / XML 1.1 processors).
  module Dtd
    module_function

    def manifest(suite_dir)
      tests = Xmlts.manifest(suite_dir).filter_map do |test|
        next unless test["type"] == "invalid"
        next unless test["exists"]
        next if test["edition"].to_s.split.any? && !test["edition"].to_s.split.include?("5")
        next if test["namespace"] == "no"

        {
          "id" => test["id"],
          "type" => test["type"],
          "expected" => test["type"] == "valid" ? "valid" : "invalid",
          "path" => test["path"],
          "exists" => test["exists"]
        }
      end
      duplicates = tests.map { |t| t["id"] }.tally.select { |_, c| c > 1 }
      raise "dtd duplicate test ids: #{duplicates.keys.first(5).join(", ")}" unless duplicates.empty?

      tests.sort_by { |test| test["id"] }
    end

    def info(entry, tests)
      counts = tests.group_by { |test| test["type"] }.transform_values(&:length)
      {
        "title" => entry["title"],
        "version" => entry["version"],
        "source_url" => entry["url"],
        "sha256" => entry["sha256"],
        "status" => "wired",
        "total" => tests.length,
        "categories" => counts,
        "missing" => tests.count { |test| !test["exists"] }
      }
    end
  end
end
