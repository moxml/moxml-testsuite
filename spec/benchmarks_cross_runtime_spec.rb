# frozen_string_literal: true

require "json"
require_relative "../benchmarks/cross_runtime_budgets"

# Guard the cross-runtime budget corpus contract (moxml-testsuite#20 /
# moxml-ruby#970): the committed workloads/budgets file stays in sync
# with the runner and the generated workloads are deterministic.
RSpec.describe "cross-runtime budget corpus" do
  let(:budgets_path) { File.expand_path("../benchmarks/cross_runtime_budgets.json", __dir__) }
  let(:budgets) { JSON.parse(File.read(budgets_path)) }

  it "declares the cross-runtime budget schema, workloads and ceilings" do
    expect(budgets["schema"]).to eq("moxml-cross-runtime-budgets/1")
    expect(budgets.fetch("workloads").keys).to contain_exactly("small", "medium", "large")
    budgets.fetch("workloads").each_value do |cfg|
      expect(cfg["records"]).to be > 0
      expect(cfg["iterations"]).to be > 0
    end
    %w[
      parse_small_median_ms parse_medium_median_ms parse_large_median_ms
      serialize_medium_ms xpath_medium_ms startup_median_ms
      peak_alloc_bytes wasm_bytes
    ].each do |key|
      expect(budgets.fetch("budgets")[key]).to be > 0
    end
  end

  it "generates deterministic workloads shared by every runtime lane" do
    first = BudgetBench.generate_workload(3)
    second = BudgetBench.generate_workload(3)
    expect(first).to eq(second)
    expect(first).to include('<catalog xmlns="urn:bench" xmlns:m="urn:meta">')
    expect(first.scan("<record ").length).to eq(3)
    expect(first).to include('id="r2"', 'm:seq="2"')
  end
end
