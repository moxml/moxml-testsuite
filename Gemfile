# frozen_string_literal: true

source "https://rubygems.org"

# Dev-only tooling: the repo is a data-definition repository, not a
# gem. The validators must keep passing with plain `ruby`.
gem "rake", "~> 13"
gem "rspec", "~> 3.13"
# The reports suite catalog resolvers (xmlts, xsd, c14n) parse XML
# catalogs with REXML, which is not a default gem on Ruby 4.
gem "rexml", "~> 3.3"
