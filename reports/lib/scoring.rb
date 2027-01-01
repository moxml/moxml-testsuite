# frozen_string_literal: true

module Reports
  # Turns raw runner outcomes into suite metrics. All scoring rules live
  # here so the report, the summary and the regression gate agree.
  module Scoring
    XMLTS_SCORED_TYPES = %w[valid not-wf error].freeze
    XMLTS_CATEGORY_ORDER = %w[valid not-wf error invalid].freeze
    SAMPLE_LIMIT = 40

    module_function

    def rate(passed, scored)
      return 0.0 if scored.zero?

      (passed.to_f / scored).round(6)
    end

    # A deterministic, bounded sample spread across failure buckets, so
    # the summary shows each kind of gap instead of the first N ids of
    # one alphabetically-earlier file.
    def sample_entries(entries, limit)
      grouped = entries.group_by { |entry| entry["bucket"].to_s }.sort.to_h
      sample = []
      index = 0
      loop do
        added = false
        grouped.each_value do |list|
          break if sample.length >= limit
          next if index >= list.length

          sample << list[index]
          added = true
        end
        break if !added || sample.length >= limit

        index += 1
      end
      sample
    end

    def check_ids!(label, expected_ids, results)
      actual_ids = results.map { |row| row["id"] }
      expected_sorted = expected_ids.sort
      actual_sorted = actual_ids.sort
      return if actual_sorted == expected_sorted

      missing = expected_sorted - actual_sorted
      extra = actual_sorted - expected_sorted
      raise "#{label}: runner result ids do not match manifest " \
            "(missing=#{missing.first(5).inspect}, extra=#{extra.first(5).inspect})"
    end

    # xmlts: the suite labels tests valid / invalid / not-wf / error.
    # The processor is a well-formedness parser, not a DTD validator:
    # - valid and error tests must be accepted (WF), not-wf must be rejected;
    # - invalid tests are well-formed but DTD-invalid, and DTD validity is
    #   not evaluated, so they are reported as not scored (N/A).
    def xmlts(manifest, results)
      check_ids!("xmlts", manifest.map { |t| t["id"] }, results)
      by_id = results.each_with_object({}) { |row, hash| hash[row["id"]] = row }

      expectations = {
        "valid" => "accepted",
        "error" => "accepted",
        "not-wf" => "rejected",
        "invalid" => "not_scored"
      }
      categories = Hash.new do |hash, key|
        hash[key] = {
          "total" => 0,
          "accepted" => 0,
          "rejected" => 0,
          "missing" => 0,
          "scored" => 0,
          "passed" => 0,
          "failed" => 0,
          "not_scored" => 0,
          "not_applicable" => 0,
          "skipped" => 0,
          "exclusions" => Hash.new(0)
        }
      end
      scored = 0
      passed = 0
      failed = 0
      not_scored = 0
      not_applicable = 0
      missing = 0
      failing = []
      failed_entries = []
      failure_buckets = Hash.new(0)

      manifest.each do |test|
        type = test["type"]
        cat = categories[type]
        cat["total"] += 1
        row = by_id[test["id"]]
        outcome = row["outcome"]

        case outcome
        when "accepted" then cat["accepted"] += 1
        when "rejected" then cat["rejected"] += 1
        when "missing" then cat["missing"] += 1
        else
          cat["rejected"] += 1
        end

        if outcome == "missing"
          missing += 1
          cat["skipped"] += 1
          cat["exclusions"]["missing file"] += 1
          next
        end

        # XMLTS applicability metadata (testcases.dtd): tests list the
        # XML editions they target, the namespace mode they require, and
        # the external-entity classes they depend on. A namespace-aware
        # parser implementing XML 1.0 5th edition / XML 1.1 must not be
        # penalised for tests that target obsolete editions or
        # namespaces-off processing. A non-validating parser that does
        # not read external entities may accept external-entity not-wf
        # tests (XMLTS norm); those tests are reported as excluded
        # rather than silently counted as failures.
        exclusion = xmlts_exclusion(test)
        if exclusion
          not_applicable += 1
          cat["not_applicable"] += 1
          cat["skipped"] += 1
          cat["exclusions"][exclusion] += 1
          next
        end

        unless XMLTS_SCORED_TYPES.include?(type)
          not_scored += 1
          cat["not_scored"] += 1
          cat["skipped"] += 1
          cat["exclusions"]["DTD validity not evaluated"] += 1
          next
        end

        scored += 1
        cat["scored"] += 1
        expected_accept = type != "not-wf"
        ok = expected_accept ? outcome == "accepted" : outcome == "rejected"
        if ok
          passed += 1
          cat["passed"] += 1
        else
          failed += 1
          cat["failed"] += 1
          failing << test["id"]
          reason = if outcome == "accepted"
                     "accepted malformed XML (expected rejection)"
                   else
                     row["reason"] || "rejected (expected acceptance)"
                   end
          bucket = if type == "not-wf"
                     "not-wf accepted"
                   else
                     "#{type} rejected"
                   end
          failure_buckets[bucket] += 1
          failed_entries << {
            "id" => test["id"],
            "category" => type,
            "bucket" => bucket,
            "reason" => reason
          }
        end
      end

      categories["invalid"] ||= {
        "total" => 0,
        "accepted" => 0,
        "rejected" => 0,
        "missing" => 0,
        "scored" => 0,
        "passed" => 0,
        "failed" => 0,
        "not_scored" => 0,
        "not_applicable" => 0,
        "skipped" => 0,
        "exclusions" => Hash.new(0)
      }
      categories["invalid"]["dtd_validity"] = "not_evaluated"
      categories["invalid"]["wf_accepted"] = categories["invalid"]["accepted"]
      categories["invalid"]["wf_rejected"] = categories["invalid"]["rejected"]

      ordered = XMLTS_CATEGORY_ORDER.each_with_object({}) do |type, hash|
        next unless categories.key?(type)

        cat = categories[type]
        cat["expectation"] = expectations.fetch(type, "accepted")
        cat["pass_rate"] = rate(cat["passed"], cat["scored"])
        cat["skipped"] = cat["total"] - cat["scored"]
        exclusions = cat["exclusions"].sort.to_h
        if exclusions.empty?
          cat.delete("exclusions")
        else
          cat["exclusions"] = exclusions
        end
        hash[type] = cat
      end
      exclusions = Hash.new(0)
      ordered.each_value do |cat|
        (cat["exclusions"] || {}).each { |reason, count| exclusions[reason] += count }
      end

      {
        "metrics" => {
          "total" => manifest.length,
          "scored" => scored,
          "passed" => passed,
          "failed" => failed,
          "skipped" => not_scored + not_applicable + missing,
          "not_scored" => not_scored,
          "not_applicable" => not_applicable,
          "missing" => missing,
          "pass_rate" => rate(passed, scored),
          "exclusions" => exclusions.sort.to_h,
          "failure_buckets" => failure_buckets.sort.to_h,
          "categories" => ordered,
          "scoring" => {
            "method" => "well-formedness agreement",
            "expectations" => {
              "valid" => "accepted",
              "error" => "accepted",
              "not-wf" => "rejected",
              "invalid" => "not scored (WF only; DTD validity not evaluated)"
            },
            "applicability" => {
              "edition" => "XML 1.0 5th edition / XML 1.1 (EDITION without 5 excluded as legacy)",
              "namespace" => "namespace-aware runtime (NAMESPACE=no excluded)",
              "external_entities" => "non-validating parser does not read external entities (external-entity not-wf excluded)"
            }
          }
        },
        "failing_ids" => failing.sort,
        "known_failures" => {
          "count" => failed,
          "sample" => sample_entries(failed_entries, SAMPLE_LIMIT)
        }
      }
    end

    # Returns the XMLTS non-applicability exclusion reason, or nil when
    # the test applies to a namespace-aware XML 1.0 5th edition / XML 1.1
    # non-validating processor that does not read external entities.
    def xmlts_exclusion(test)
      edition = test["edition"].to_s.strip
      if !edition.empty? && !edition.split.include?("5")
        return "legacy XML 1.0 edition (1-4)"
      end
      return "NAMESPACE=no (namespace-unaware test)" if test["namespace"] == "no"
      if test["type"] == "not-wf"
        if %w[general parameter both].include?(test["entities"].to_s)
          return "external-entity not-wf (non-validating parser)"
        end
        if test["external_subset"]
          return "external-subset not-wf (non-validating parser)"
        end
      end

      nil
    end

    # DTD validation corpus derived from XMLTS valid/invalid categories.
    def dtd(manifest, results)
      status_suite_result(
        manifest, results,
        group_of: ->(test) { test["type"] },
        by_kind: { "valid" => "valid rejected", "invalid" => "invalid accepted" },
        scoring: {
          "method" => "DTD validation verdict (valid documents validate, invalid documents fail)",
          "notes" => "valid XMLTS documents must validate against their DOCTYPE; invalid documents are well-formed but must fail DTD validation. Legacy XML 1.0 editions and NAMESPACE=no tests are excluded by the manifest."
        }
      )
    end

    # html5lib tree-construction: exact match of the serialized tree.
    # Tests that require the scripting flag or a foreign fragment context
    # are reported as unsupported, not scored.
    def html5lib(manifest, results)
      check_ids!("html5lib", manifest.map { |t| t["id"] }, results)
      by_id = results.each_with_object({}) { |row, hash| hash[row["id"]] = row }

      totals = Hash.new(0)
      by_kind = {
        "document" => Hash.new(0),
        "fragment" => Hash.new(0)
      }
      categories = Hash.new do |hash, key|
        hash[key] = {
          "total" => 0,
          "passed" => 0,
          "failed" => 0,
          "unsupported" => 0,
          "missing" => 0,
          "exclusions" => Hash.new(0)
        }
      end
      failing = []
      failed_entries = []
      unsupported_entries = []
      failure_buckets = Hash.new(0)
      unsupported_buckets = Hash.new(0)

      manifest.each do |test|
        row = by_id[test["id"]]
        status = row["status"]
        kind = test["fragment"] ? "fragment" : "document"
        category = test["category"] || "tree-construction"
        cat = categories[category]
        totals[status] += 1
        by_kind[kind][status] += 1
        cat["total"] += 1

        case status
        when "pass"
          cat["passed"] += 1
        when "fail"
          cat["failed"] += 1
          failing << test["id"]
          diff = row["first_diff"].to_s
          reason = row["reason"] || diff
          reason = "tree mismatch" if reason.to_s.empty?
          bucket = if row["reason"]
                     "parse error"
                   elsif diff.match?(/expected (?:Some\()?"<!DOCTYPE/)
                     "DOCTYPE mismatch"
                   else
                     "tree mismatch"
                   end
          failure_buckets[bucket] += 1
          failed_entries << {
            "id" => test["id"],
            "category" => category,
            "bucket" => bucket,
            "reason" => reason
          }
        when "unsupported"
          reason = row["reason"].to_s
          bucket = html5lib_unsupported_bucket(reason)
          cat["unsupported"] += 1
          cat["exclusions"][bucket] += 1
          unsupported_buckets[bucket] += 1
          unsupported_entries << {
            "id" => test["id"],
            "category" => category,
            "reason" => reason
          }
        when "missing"
          cat["missing"] += 1
          cat["exclusions"]["missing"] += 1
        when "skipped"
          cat["exclusions"]["skipped"] += 1
        else
          cat["exclusions"]["other (#{status})"] += 1
        end
      end

      categories = categories.sort.to_h
      categories.each_value do |cat|
        cat["scored"] = cat["passed"] + cat["failed"]
        cat["skipped"] = cat["total"] - cat["scored"]
        cat["pass_rate"] = rate(cat["passed"], cat["scored"])
        exclusions = cat["exclusions"].sort.to_h
        if exclusions.empty?
          cat.delete("exclusions")
        else
          cat["exclusions"] = exclusions
        end
      end

      scored = totals["pass"] + totals["fail"]
      {
        "metrics" => {
          "total" => manifest.length,
          "scored" => scored,
          "passed" => totals["pass"],
          "failed" => totals["fail"],
          "unsupported" => totals["unsupported"],
          "missing" => totals["missing"],
          "skipped" => manifest.length - scored,
          "pass_rate" => rate(totals["pass"], scored),
          "failure_buckets" => failure_buckets.sort.to_h,
          "unsupported_buckets" => unsupported_buckets.sort.to_h,
          "categories" => categories,
          "by_kind" => by_kind.transform_values do |counts|
            passed = counts["pass"]
            failed = counts["fail"]
            {
              "scored" => passed + failed,
              "passed" => passed,
              "failed" => failed,
              "unsupported" => counts["unsupported"],
              "pass_rate" => rate(passed, passed + failed)
            }
          end,
          "scoring" => {
            "method" => "exact tree match (html5lib tree-dump format)",
            "notes" => "parser errors are not compared; #script-on tests, foreign " \
                       "(svg/math) fragment contexts and template contents are scored " \
                       "(template children serialize under the content pseudo-node)."
          }
        },
        "failing_ids" => failing.sort,
        "known_failures" => {
          "count" => totals["fail"],
          "sample" => sample_entries(failed_entries, SAMPLE_LIMIT)
        },
        "unsupported" => {
          "count" => totals["unsupported"],
          "sample" => unsupported_entries.sort_by { |e| e["id"] }.first(SAMPLE_LIMIT)
        }
      }
    end

    def html_encoding(manifest, results)
      check_ids!("html5lib-encoding", manifest.map { |t| t["id"] }, results)
      by_id = results.each_with_object({}) { |row, hash| hash[row["id"]] = row }
      totals = Hash.new(0)
      failing = []
      failed_entries = []
      failure_buckets = Hash.new(0)

      manifest.each do |test|
        row = by_id[test["id"]]
        status = row["status"]
        totals[status] += 1
        next unless status == "fail"

        failing << test["id"]
        reason = row["reason"].to_s
        bucket = row["expected"] ? "#{row['expected']} mismatch" : "other"
        failure_buckets[bucket] += 1
        failed_entries << {
          "id" => test["id"],
          "bucket" => bucket,
          "reason" => reason
        }
      end

      scored = totals["pass"] + totals["fail"]
      {
        "metrics" => {
          "total" => manifest.length,
          "scored" => scored,
          "passed" => totals["pass"],
          "failed" => totals["fail"],
          "unsupported" => 0,
          "missing" => 0,
          "not_scored" => manifest.length - scored,
          "pass_rate" => rate(totals["pass"], scored),
          "failure_buckets" => failure_buckets.sort.to_h,
          "breakdown" => {
            "encoding-sniff" => {
              "total" => manifest.length,
              "scored" => scored,
              "passed" => totals["pass"],
              "failed" => totals["fail"],
              "not_scored" => manifest.length - scored,
              "pass_rate" => rate(totals["pass"], scored)
            }
          },
          "scoring" => {
            "method" => "exact canonical HTML encoding label match",
            "notes" => "html5lib-tests encoding/*.dat: BOM > transport > first-1024-byte " \
                       "meta prescan > windows-1252 default. Seven legacy vectors place a " \
                       "meta declaration after the 1024-byte prescan limit and expect the " \
                       "pre-limit behavior; WHATWG and html5lib 1.1 return the default."
          }
        },
        "failing_ids" => failing.sort,
        "known_failures" => {
          "count" => totals["fail"],
          "sample" => sample_entries(failed_entries, SAMPLE_LIMIT)
        }
      }
    end

    def html_serializer(manifest, results)
      check_ids!("html5lib-serializer", manifest.map { |t| t["id"] }, results)
      by_id = results.each_with_object({}) { |row, hash| hash[row["id"]] = row }
      totals = Hash.new(0)
      categories = Hash.new do |hash, key|
        hash[key] = { "total" => 0, "passed" => 0, "failed" => 0 }
      end
      failing = []
      failed_entries = []
      failure_buckets = Hash.new(0)

      manifest.each do |test|
        row = by_id[test["id"]]
        status = row["status"]
        category = test["category"] || "serializer"
        cat = categories[category]
        totals[status] += 1
        cat["total"] += 1
        if status == "pass"
          cat["passed"] += 1
        else
          cat["failed"] += 1 if status == "fail"
          failing << test["id"] if status == "fail"
          next unless status == "fail"

          bucket = "#{category} mismatch"
          failure_buckets[bucket] += 1
          failed_entries << {
            "id" => test["id"],
            "category" => category,
            "bucket" => bucket,
            "reason" => row["reason"].to_s
          }
        end
      end

      scored = totals["pass"] + totals["fail"]
      breakdown = categories.sort.to_h
      breakdown.each_value do |cat|
        cat["scored"] = cat["passed"] + cat["failed"]
        cat["not_scored"] = cat["total"] - cat["scored"]
        cat["pass_rate"] = rate(cat["passed"], cat["scored"])
      end
      {
        "metrics" => {
          "total" => manifest.length,
          "scored" => scored,
          "passed" => totals["pass"],
          "failed" => totals["fail"],
          "unsupported" => 0,
          "missing" => 0,
          "not_scored" => manifest.length - scored,
          "pass_rate" => rate(totals["pass"], scored),
          "failure_buckets" => failure_buckets.sort.to_h,
          "breakdown" => breakdown,
          "scoring" => {
            "method" => "exact serialized output match (accepting any listed expected alternative)",
            "notes" => "html5lib-tests serializer/*.test token streams: core, options, " \
                       "whitespace, injectmeta and optionaltags vectors. The secondary " \
                       "xhtml expected variants are not scored."
          }
        },
        "failing_ids" => failing.sort,
        "known_failures" => {
          "count" => totals["fail"],
          "sample" => sample_entries(failed_entries, SAMPLE_LIMIT)
        }
      }
    end

    def html_tokenizer(manifest, results)
      check_ids!("html5lib-tokenizer", manifest.map { |t| t["id"] }, results)
      by_id = results.each_with_object({}) { |row, hash| hash[row["id"]] = row }
      totals = Hash.new(0)
      categories = Hash.new do |hash, key|
        hash[key] = { "total" => 0, "passed" => 0, "failed" => 0 }
      end
      failing = []
      failed_entries = []
      failure_buckets = Hash.new(0)

      manifest.each do |test|
        row = by_id[test["id"]]
        status = row["status"].to_s
        category = test["category"] || "tokenizer"
        cat = categories[category]
        totals[status] += 1 if %w[pass fail].include?(status)
        cat["total"] += 1
        if status == "pass"
          cat["passed"] += 1
        elsif status == "fail"
          cat["failed"] += 1
          failing << test["id"]
          bucket = "#{category} mismatch"
          failure_buckets[bucket] += 1
          failed_entries << {
            "id" => test["id"],
            "category" => category,
            "bucket" => bucket,
            "reason" => row["reason"].to_s
          }
        end
      end

      scored = totals["pass"] + totals["fail"]
      breakdown = categories.sort.to_h
      breakdown.each_value do |cat|
        cat["scored"] = cat["passed"] + cat["failed"]
        cat["not_scored"] = cat["total"] - cat["scored"]
        cat["pass_rate"] = rate(cat["passed"], cat["scored"])
      end
      {
        "metrics" => {
          "total" => manifest.length,
          "scored" => scored,
          "passed" => totals["pass"],
          "failed" => totals["fail"],
          "unsupported" => 0,
          "missing" => 0,
          "not_scored" => manifest.length - scored,
          "pass_rate" => rate(totals["pass"], scored),
          "failure_buckets" => failure_buckets.sort.to_h,
          "breakdown" => breakdown,
          "scoring" => {
            "method" => "exact token-stream match (one run per initial state)",
            "notes" => "html5lib-tests tokenizer/*.test: DOCTYPE/StartTag/EndTag/" \
                       "Comment/Character tokens with adjacent Character tokens coalesced; " \
                       "doubleEscaped strings unescaped; xmlViolation vectors run with the " \
                       "spec's optional XML infoset coercion tweaks."
          }
        },
        "failing_ids" => failing.sort,
        "known_failures" => {
          "count" => totals["fail"],
          "sample" => sample_entries(failed_entries, SAMPLE_LIMIT)
        }
      }
    end

    def html5lib_unsupported_bucket(reason)
      if reason.start_with?("script-on")
        "script-on (no scripting flag)"
      elsif reason.include?("legacy html5lib-tests snapshot")
        "legacy snapshot spec drift (WHATWG processing instructions)"
      elsif reason.include?("foreign fragment context")
        "foreign fragment context (svg/math)"
      elsif reason.include?("fragment context")
        "fragment context not exposed by fragment API"
      else
        "other"
      end
    end

    # XSD 1.0 suite: schemaTest (compile validity) + instanceTest
    # (validate doc against compiled schema). Not-applicable instances
    # are those whose schema is expected invalid under XSD 1.0.
    def xsd(groups, results)
      expected_ids = []
      groups.each do |group|
        schema_test = group["schema_test"]
        expected_ids << schema_test["id"] if schema_test
        group["instances"].each { |instance| expected_ids << instance["id"] }
      end
      check_ids!("xsd", expected_ids, results)
      by_id = results.each_with_object({}) { |row, hash| hash[row["id"]] = row }

      breakdown = {
        "schema" => Hash.new(0),
        "instance" => Hash.new(0)
      }
      failing = []
      failed_entries = []
      failure_buckets = Hash.new(0)

      results.each do |row|
        kind = row["kind"]
        status = row["status"]
        breakdown[kind][status] += 1
        next unless status == "fail"

        failing << row["id"]
        reason = row["reason"].to_s
        bucket = if kind == "schema"
                   if reason.start_with?("schema unexpectedly accepted")
                     "schema: invalid accepted"
                   elsif reason.start_with?("schema compile failed")
                     "schema: valid rejected"
                   else
                     "schema: other"
                   end
                 elsif reason.start_with?("expected valid, got invalid")
                   "instance: valid rejected"
                 elsif reason.start_with?("expected invalid, got valid")
                   "instance: invalid accepted"
                 elsif reason.start_with?("schema compile failed")
                   "instance: blocked by schema compile failure"
                 else
                   "instance: other"
                 end
        failure_buckets[bucket] += 1
        failed_entries << {
          "id" => row["id"],
          "kind" => kind,
          "bucket" => bucket,
          "reason" => row["reason"] || "validation mismatch"
        }
      end

      schema = breakdown["schema"]
      instance = breakdown["instance"]
      scored = results.count { |row| %w[pass fail].include?(row["status"]) }
      passed = results.count { |row| row["status"] == "pass" }
      failed = results.count { |row| row["status"] == "fail" }
      not_scored = results.count { |row| row["status"] == "not_scored" }
      not_applicable = results.count { |row| row["status"] == "not_applicable" }
      missing = results.count { |row| row["status"] == "missing" }

      {
        "metrics" => {
          "total" => results.length,
          "scored" => scored,
          "passed" => passed,
          "failed" => failed,
          "not_scored" => not_scored,
          "not_applicable" => not_applicable,
          "missing" => missing,
          "pass_rate" => rate(passed, scored),
          "failure_buckets" => failure_buckets.sort.to_h,
          "breakdown" => {
            "schema" => summarize_xsd_kind(schema),
            "instance" => summarize_xsd_kind(instance)
          },
          "scoring" => {
            "method" => "schema compile validity + instance validation validity",
            "notes" => "schemaTest passes when compile accepts a valid schema or " \
                       "rejects an invalid one; instanceTest passes when validate's " \
                       "valid/invalid verdict matches the catalog."
          }
        },
        "failing_ids" => failing.sort,
        "known_failures" => {
          "count" => failed,
          "sample" => sample_entries(failed_entries, SAMPLE_LIMIT)
        }
      }
    end

    def summarize_xsd_kind(counts)
      passed = counts["pass"]
      failed = counts["fail"]
      scored = passed + failed
      {
        "total" => counts.values.sum,
        "scored" => scored,
        "passed" => passed,
        "failed" => failed,
        "not_scored" => counts["not_scored"],
        "not_applicable" => counts["not_applicable"],
        "missing" => counts["missing"],
        "pass_rate" => rate(passed, scored)
      }
    end

    # Shared shape for the status-row suites (toml, yaml, json, json-jcs,
    # c14n, relaxng): the runner reports pass/fail/missing (and
    # not_scored/unsupported where applicable) plus an optional failure
    # bucket. `group_of` names the test's breakdown row (its category,
    # variant, or expected verdict); `extra_groups_of` returns additional
    # breakdown rows the test also belongs to (e.g. the tree subset).
    def status_suite(manifest, results, group_of:, by_kind:, scoring:,
                     extra_groups_of: ->(_test) { [] })
      check_ids!("status-suite", manifest.map { |test| test["id"] }, results)
      by_id = results.each_with_object({}) { |row, hash| hash[row["id"]] = row }
      totals = Hash.new(0)
      breakdown = Hash.new { |hash, key| hash[key] = Hash.new(0) }
      failure_buckets = Hash.new(0)
      failing = []
      failed_entries = []

      manifest.each do |test|
        row = by_id.fetch(test["id"])
        status = row["status"]
        group = group_of.call(test)
        totals[status] += 1
        breakdown[group][status] += 1
        extra_groups_of.call(test).each do |extra|
          breakdown[extra][status] += 1
        end
        next unless status == "fail"

        failing << test["id"]
        bucket = row["bucket"] || by_kind.fetch(group, "other")
        failure_buckets[bucket] += 1
        failed_entries << {
          "id" => test["id"],
          "kind" => group,
          "bucket" => bucket,
          "reason" => row["reason"] || bucket
        }
      end

      [metrics_hash(totals, manifest.length, breakdown, failure_buckets, scoring),
       failing.sort,
       { "count" => totals["fail"], "sample" => sample_entries(failed_entries, SAMPLE_LIMIT) }]
    end

    def metrics_hash(totals, total, breakdown, failure_buckets, scoring)
      scored = totals["pass"] + totals["fail"]
      compact_breakdown = breakdown.transform_values do |counts|
        passed = counts["pass"]
        failed = counts["fail"]
        group_scored = passed + failed
        entry = {
          "total" => counts.values.sum,
          "scored" => group_scored,
          "passed" => passed,
          "failed" => failed,
          "not_scored" => counts["not_scored"],
          "unsupported" => counts["unsupported"],
          "missing" => counts["missing"],
          "pass_rate" => rate(passed, group_scored)
        }
        entry.delete_if do |key, value|
          %w[not_scored unsupported missing].include?(key) && value.zero?
        end
        entry
      end
      metrics = {
        "total" => total,
        "scored" => scored,
        "passed" => totals["pass"],
        "failed" => totals["fail"],
        "not_scored" => totals["not_scored"],
        "unsupported" => totals["unsupported"],
        "missing" => totals["missing"],
        "pass_rate" => rate(totals["pass"], scored),
        "failure_buckets" => failure_buckets.sort.to_h,
        "breakdown" => compact_breakdown,
        "scoring" => scoring
      }
      metrics.delete_if do |key, value|
        %w[not_scored unsupported missing].include?(key) && value.zero?
      end
    end

    def status_suite_result(manifest, results, **options)
      metrics, failing, known = status_suite(manifest, results, **options)
      {
        "metrics" => metrics,
        "failing_ids" => failing,
        "known_failures" => known
      }
    end

    # toml-test: valid documents must parse and their parsed value must
    # equal the expected typed-JSON wire value; invalid documents must
    # be rejected. The TOML 1.0 file list scopes the scored set.
    def toml(manifest, results)
      status_suite_result(
        manifest, results,
        group_of: ->(test) { test["kind"] },
        by_kind: { "valid" => "valid rejected", "invalid" => "invalid accepted" },
        scoring: {
          "method" => "parsed value equality + validity",
          "notes" => "valid documents are compared semantically against the " \
                     "toml-test typed-JSON wire value (numeric floats, datetime " \
                     "instants, integer/string/bool exact); invalid documents " \
                     "must be rejected. The toml-test files-toml-1.0.0 list " \
                     "selects the TOML 1.0 cases."
        }
      )
    end

    # yaml-test-suite data variant: valid documents must parse and
    # (where in.json is present) their data model must equal the
    # expected JSON documents; invalid documents must be rejected.
    def yaml(manifest, results)
      status_suite_result(
        manifest, results,
        group_of: ->(test) { test["kind"] },
        extra_groups_of: lambda do |test|
          test["expected_documents"] ? ["tree"] : []
        end,
        by_kind: { "valid" => "valid rejected", "invalid" => "invalid accepted" },
        scoring: {
          "method" => "parse validity + data-model (tree) equality",
          "notes" => "valid documents must parse under the YAML 1.2 core schema " \
                     "and, where the data variant carries in.json, their data " \
                     "model must equal the expected JSON documents (numbers " \
                     "compared by value); invalid documents (empty error file) " \
                     "must be rejected. The 'tree' breakdown covers the valid " \
                     "documents that carry in.json."
        }
      )
    end

    # JSONTestSuite: y_* must be accepted, n_* must be rejected, i_*
    # are implementation-defined and reported as not scored.
    def json(manifest, results)
      status_suite_result(
        manifest, results,
        group_of: lambda do |test|
          case test["kind"]
          when "accept" then "accept"
          when "reject" then "reject"
          else "undefined"
          end
        end,
        by_kind: { "accept" => "valid rejected", "reject" => "invalid accepted" },
        scoring: {
          "method" => "RFC 8259 acceptance/rejection agreement",
          "notes" => "y_* documents must be accepted, n_* documents must be " \
                     "rejected; i_* documents are implementation-defined and " \
                     "reported as not scored. Input must be valid UTF-8."
        }
      )
    end

    # RFC 8785 (JCS) vectors: canonical form must match the published
    # expected output byte-for-byte.
    def json_jcs(manifest, results)
      status_suite_result(
        manifest, results,
        group_of: ->(_test) { "vectors" },
        by_kind: { "vectors" => "canonical form mismatch" },
        scoring: {
          "method" => "RFC 8785 canonical form equality",
          "notes" => "each vector input is canonicalized and the canonical " \
                     "bytes are compared with the published expected output."
        }
      )
    end

    # W3C C14N / Exc-C14N / C14N 1.1 known-answer vectors: canonical
    # form must match the expected output byte-for-byte.
    def c14n(manifest, results)
      status_suite_result(
        manifest, results,
        group_of: ->(test) { test["variant"] },
        extra_groups_of: ->(test) { [test["xpath"] ? "subset" : "full"] },
        by_kind: { "subset" => "canonical form mismatch" },
        scoring: {
          "method" => "canonical form equality",
          "notes" => "each vector's canonical form is compared byte-for-byte " \
                     "with the expected output. Variant directories select the " \
                     "algorithm and comment handling; .xpath vectors compare an " \
                     "XPath-selected node-set subset and .ns vectors carry the " \
                     "Exclusive C14N InclusiveNamespaces prefix list."
        }
      )
    end

    # ISO Schematron conformance fixture expectations derived from the
    # official Schematron/schematron-test XSpec files: each XSpec
    # expectation (assert/report raised or not raised) is one case with
    # the expected finding id.
    def schematron(manifest, results)
      status_suite_result(
        manifest, results,
        group_of: ->(test) { test["category"] },
        extra_groups_of: ->(test) { [test["expectation"]] },
        by_kind: {
          "assert" => "expected assert not raised",
          "report" => "expected report not raised",
          "not-assert" => "unexpected assert raised",
          "not-report" => "unexpected report raised"
        },
        scoring: {
          "method" => "ISO Schematron assertion/report expectation",
          "notes" => "each case is one XSpec expectation from the pinned " \
                     "Schematron/schematron-test fixtures: assert/report must " \
                     "appear as a failed-assert/successful-report finding with " \
                     "the expected id; not-assert/not-report must not appear."
        }
      )
    end

    # W3C QT3 XPath 3.1 function-library subset: self-contained direct
    # assertions are compared by value (assert-eq/assert-true/false/
    # assert-string-value).
    def qt3(manifest, results)
      status_suite_result(
        manifest, results,
        group_of: ->(test) { test["category"] },
        extra_groups_of: ->(test) { [test["expectation"]] },
        by_kind: {
          "assert-eq" => "assert-eq mismatch",
          "assert-true" => "assert-true mismatch",
          "assert-false" => "assert-false mismatch",
          "assert-string-value" => "assert-string-value mismatch"
        },
        scoring: {
          "method" => "XPath 3.1 expression evaluation value equality",
          "notes" => "each case evaluates a self-contained QT3 fn-file " \
                     "expression through the XPath 2.0/3.1 lane and compares " \
                     "the result with the catalog's direct assertion " \
                     "(assert-eq/assert-true/assert-false/assert-string-value). " \
                     "Cases with environments, dependencies or complex " \
                     "result assertions are outside this subset."
        }
      )
    end

    # W3C XSLT 3.0 test-set subset: stylesheet applied to source document
    # must produce XML equivalent to the catalog's assert-xml result.
    def xslt(manifest, results)
      status_suite_result(
        manifest, results,
        group_of: ->(test) { test["category"] },
        by_kind: { "assert-xml" => "assert-xml mismatch" },
        scoring: {
          "method" => "XSLT assert-xml equivalence",
          "notes" => "each case compiles and applies the catalog stylesheet " \
                     "to its source document and compares the serialized result " \
                     "with the assert-xml expectation (canonical XML equality). " \
                     "Single-stylesheet, single-source assert-xml cases from the " \
                     "pinned test-set subset only."
        }
      )
    end

    # RELAX NG suite: valid instances must validate, invalid instances
    # must be rejected, schema_error instances require the schema to be
    # rejected at compile time.
    def relaxng(groups, results)
      instances = groups.flat_map { |group| group["instances"] }
      status_suite_result(
        instances, results,
        group_of: ->(instance) { instance["expected"] || "unknown" },
        by_kind: {
          "valid" => "expected valid, rejected",
          "invalid" => "expected invalid, accepted",
          "schema_error" => "schema unexpectedly compiled"
        },
        scoring: {
          "method" => "RELAX NG validation verdict + schema compile verdict",
          "notes" => "a valid instance must validate against its schema, an " \
                     "invalid instance must be rejected, and a schema_error " \
                     "case requires the schema to be rejected at compile time. " \
                     "The expected verdict is the result/.err line from the " \
                     "corpus (validates / fails to validate / schema error)."
        }
      )
    end
  end
end
