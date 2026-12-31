# frozen_string_literal: true

require "shellwords"

MOXML_DIR = ENV.fetch("MOXML_PATH", File.expand_path("../moxml", __dir__))
MOXML_RS_DIR = ENV.fetch("MOXML_RS_PATH",
                         File.expand_path("../moxml-rs", __dir__))

desc "Prove the dataset's cases are identical to the moxml reference export"
task :validate do
  sh "ruby #{File.join(__dir__, 'tools', 'validate.rb')}"
end

desc "Validate every row against schema/test.schema.json (fail-closed subset)"
task :schema do
  sh "ruby #{File.join(__dir__, 'tools', 'validate_schema.rb')}"
end

desc "Validate the identity corpus (schema + invariants)"
task :identity do
  sh "ruby #{File.join(__dir__, 'tools', 'validate_identity.rb')}"
end

desc "Validate the cross-runtime capability matrix (schema + gaps)"
task :capabilities do
  sh "ruby #{File.join(__dir__, 'tools', 'validate_capability_matrix.rb')}"
end

desc "All validations (identity + schema + capabilities)"
task all: %i[validate schema identity capabilities]

namespace :capability do
  desc "Regenerate tests/capability-matrix.json from the four runtimes"
  task :regen do
    sh "ruby #{File.join(__dir__, 'tools', 'capability_matrix.rb')} " \
       "--out #{File.join(__dir__, 'tests', 'capability-matrix.json')}"
  end
end

namespace :corpus do
  desc "Regenerate tests/ from the moxml reference checkout (MOXML_PATH)"
  task :regen do
    sh "cd #{MOXML_DIR.shellescape} && " \
       "bundle exec rake conformance:export >/dev/null"
    cp File.join(MOXML_DIR, "conformance", "moxml-conformance.json"),
       File.join(__dir__, "tests", "moxml-conformance.json")
    puts "corpus: regenerated tests/moxml-conformance.json from #{MOXML_DIR}"
  end

  desc "Regenerate tests/data-plane-rows.json " \
       "from the moxml-rs row reference (MOXML_RS_PATH)"
  task :regen_rows do
    sh "cd #{MOXML_RS_DIR.shellescape} && " \
       "cargo run --quiet --bin export_rows -- " \
       "#{File.join(__dir__, 'tests', 'data-plane-rows.json').shellescape}"
    puts "corpus: regenerated tests/data-plane-rows.json from #{MOXML_RS_DIR}"
  end

  desc "Regenerate tests/identity-corpus.json " \
       "from the moxml reference checkout (MOXML_PATH)"
  task :regen_identity do
    sh "cd #{MOXML_DIR.shellescape} && " \
       "bundle exec rake identity:export >/dev/null"
    cp File.join(MOXML_DIR, "conformance", "identity-corpus.json"),
       File.join(__dir__, "tests", "identity-corpus.json")
    puts "corpus: regenerated tests/identity-corpus.json from #{MOXML_DIR}"
  end

  desc "Fail if the dataset drifts from the reference (same as validate)"
  task :check do
    sh "ruby #{File.join(__dir__, 'tools', 'validate.rb')}"
  end
end

desc "The tool-guard spec suite"
task :spec do
  sh "bundle exec rspec"
end

task default: :all
