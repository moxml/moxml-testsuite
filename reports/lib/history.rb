# frozen_string_literal: true

require "json"

module Reports
  # Records dated report snapshots in reports/history.json so the site
  # can render pass-rate trends per runtime/suite. Each snapshot keeps
  # the measured versions and per-suite pass counts; a re-run that
  # records the same commit, versions and measurements is not appended
  # twice.
  module History
    SCHEMA = 1
    MAX_SNAPSHOTS = 200
    module_function

    def empty
      { "schema" => SCHEMA, "snapshots" => [] }
    end

    def load(path)
      return empty unless File.file?(path)

      data = JSON.parse(File.read(path))
      unless data["schema"] == SCHEMA
        raise "#{path}: unsupported history schema #{data["schema"].inspect}"
      end

      data["snapshots"] ||= []
      data
    end

    # The compact snapshot of one latest.json report.
    def snapshot(latest)
      {
        "generated_at" => latest["generated_at"],
        "commit" => latest["commit"],
        "environment" => latest["environment"],
        "implementations" => latest.fetch("implementations").transform_values do |impl|
          {
            "version" => impl["version"],
            "pin" => impl["pin"],
            "engines" => impl.dig("runtime", "engines"),
            "suites" => impl.fetch("suites").transform_values do |result|
              metrics = result.fetch("metrics")
              {
                "total" => metrics["total"],
                "scored" => metrics["scored"],
                "passed" => metrics["passed"],
                "failed" => metrics["failed"],
                "pass_rate" => metrics["pass_rate"]
              }
            end
          }
        end
      }
    end

    # Appends the report's snapshot to the history at `path` unless the
    # last recorded snapshot has the same commit, versions and
    # measurements. Returns [history, appended].
    def record(path, latest)
      history = load(path)
      snapshot = snapshot(latest)
      last = history["snapshots"].last
      return [history, false] if same_measurements?(last, snapshot)

      history["snapshots"] << snapshot
      history["snapshots"] = history["snapshots"].last(MAX_SNAPSHOTS)
      [history, true]
    end

    def same_measurements?(left, right)
      return false if left.nil?

      strip_time(left) == strip_time(right)
    end

    def strip_time(snapshot)
      snapshot.reject { |key, _| key == "generated_at" }
    end

    # Trend series for one implementation and suite:
    # [[generated_at, pass_rate], ...] in snapshot order.
    def series(history, impl_id, suite_id)
      history.fetch("snapshots", []).filter_map do |snapshot|
        result = snapshot.dig("implementations", impl_id, "suites", suite_id)
        next if result.nil?

        [snapshot["generated_at"], result["pass_rate"]]
      end
    end
  end
end
