require_relative "lib/demo_atom/version"

Gem::Specification.new do |spec|
  spec.name = "demo_atom"
  spec.version = DemoAtom::VERSION
  spec.authors = ["Fixture"]
  spec.summary = "Fixture ATOM"
  spec.license = "MIT"
  spec.files = []

  spec.add_dependency "alpha", ">= 2.0"
  spec.add_dependency "dual"
  spec.add_dependency "exprgem"
  spec.add_dependency "ghost"
  spec.add_dependency "nolic"
  spec.add_dependency "oddlic"
  spec.add_dependency "proprietary"
  spec.add_development_dependency "pg"
end
