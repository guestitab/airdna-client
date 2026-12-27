require_relative 'lib/airdna/version'

Gem::Specification.new do |spec|
  spec.name = 'airdna-client'
  spec.version = Airdna::VERSION
  spec.authors = ['Guestit']
  spec.homepage = 'https://github.com/guestitab/airdna-client'
  spec.license = 'Nonstandard'
  spec.summary = 'Ruby client for the AirDNA Enterprise API'
  spec.description = 'Search markets, compare monthly rental metrics, estimate property revenue and fetch listings in bulk.'
  spec.required_ruby_version = '>= 4.0'
  spec.metadata = {
    'source_code_uri' => spec.homepage,
    'bug_tracker_uri' => "#{spec.homepage}/issues",
    'allowed_push_host' => 'https://rubygems.org',
    'rubygems_mfa_required' => 'true'
  }
  spec.files = Dir['README.md', 'lib/**/*.rb', 'sig/**/*.rbs']
  spec.require_paths = ['lib']

  spec.add_dependency 'faraday'
  spec.add_dependency 'faraday-retry'
end
