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

      categories = Hash.new do |hash, key|
        hash[key] = {
          "total" => 0,
          "accepted" => 0,
          "rejected" => 0,
          "missing" => 0
        }
      end
      scored = 0
      passed = 0
      failed = 0
      not_scored = 0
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
          next
        end

        unless XMLTS_SCORED_TYPES.include?(type)
          not_scored += 1
          next
        end

        scored += 1
        expected_accept = type != "not-wf"
        ok = expected_accept ? outcome == "accepted" : outcome == "rejected"
        if ok
          passed += 1
        else
          failed += 1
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
        "missing" => 0
      }
      categories["invalid"]["dtd_validity"] = "not_evaluated"
      categories["invalid"]["wf_accepted"] = categories["invalid"]["accepted"]
      categories["invalid"]["wf_rejected"] = categories["invalid"]["rejected"]

      ordered = XMLTS_CATEGORY_ORDER.each_with_object({}) do |type, hash|
        hash[type] = categories[type] if categories.key?(type)
      end

      {
        "metrics" => {
          "total" => manifest.length,
          "scored" => scored,
          "passed" => passed,
          "failed" => failed,
          "not_scored" => not_scored,
          "missing" => missing,
          "pass_rate" => rate(passed, scored),
          "failure_buckets" => failure_buckets.sort.to_h,
          "categories" => ordered,
          "scoring" => {
            "method" => "well-formedness agreement",
            "expectations" => {
              "valid" => "accepted",
              "error" => "accepted",
              "not-wf" => "rejected",
              "invalid" => "not scored (WF only; DTD validity not evaluated)"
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
      failing = []
      failed_entries = []
      unsupported_entries = []
      failure_buckets = Hash.new(0)
      unsupported_buckets = Hash.new(0)

      manifest.each do |test|
        row = by_id[test["id"]]
        status = row["status"]
        kind = test["fragment"] ? "fragment" : "document"
        totals[status] += 1
        by_kind[kind][status] += 1

        case status
        when "fail"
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
            "bucket" => bucket,
            "reason" => reason
          }
        when "unsupported"
          reason = row["reason"].to_s
          bucket = if reason.start_with?("script-on")
                     "script-on (no scripting flag)"
                   elsif reason.include?("foreign fragment context")
                     "foreign fragment context (svg/math)"
                   elsif reason.include?("fragment context")
                     "fragment context not exposed by fragment API"
                   else
                     "other"
                   end
          unsupported_buckets[bucket] += 1
          unsupported_entries << {
            "id" => test["id"],
            "reason" => reason
          }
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
          "pass_rate" => rate(totals["pass"], scored),
          "failure_buckets" => failure_buckets.sort.to_h,
          "unsupported_buckets" => unsupported_buckets.sort.to_h,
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
            "notes" => "parser errors are not compared; #script-on tests and " \
                       "foreign (svg/math) fragment contexts are unsupported and not scored."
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
  end
end
