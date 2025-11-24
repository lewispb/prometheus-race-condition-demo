#!/usr/bin/env ruby
# frozen_string_literal: true

#
# Single-File Rails App with Prometheus Mmap Histograms
#
# This Rails application demonstrates a race condition in prometheus-client-mmap
# when multiple Puma workers concurrently update histogram metrics.
#
# The app runs with:
# - 4 Puma workers (preload_app! enabled)
# - yabeda-rails middleware for request metrics
# - prometheus-client-mmap for multi-process metrics aggregation
#
# Metrics endpoint: http://localhost:9394/metrics
# HTTP endpoints: http://localhost:3000/ and http://localhost:3000/about
#

require "bundler/inline"

gemfile(true) do
  source "https://rubygems.org"

  gem "rails"
  gem "puma"
  gem "yabeda"
  gem "yabeda-rails", require: false
  gem "yabeda-puma-plugin"
  gem "yabeda-prometheus-mmap"

  if ENV["FIXED"]
    gem "prometheus-client-mmap", git: "https://gitlab.com/jeremy11/prometheus-client-mmap.git", branch: "fix-histogram-read-consistency"
  else
    gem "prometheus-client-mmap"
  end
end

require "action_controller/railtie"
require "prometheus/client/support/puma"

# Configure PID provider for mmap to distinguish metrics from different workers
Prometheus::Client.configuration.pid_provider = Prometheus::Client::Support::Puma.method(:worker_pid_provider)

class SingleFileApp < Rails::Application
  config.load_defaults Rails::VERSION::STRING.to_f
  config.root = __dir__
  config.eager_load = false
  config.hosts << "localhost"
  config.secret_key_base = "secret_key_base"
  config.logger = Logger.new($stdout)
end

Rails.application.initialize!

# Install yabeda-rails middleware to track request duration
require "yabeda/rails"
Yabeda::Rails.install!

# Configure Yabeda after Rails initializes
Yabeda::Rails.config.controller_name_case = :camel

Rails.application.routes.draw do
  root "home#index"
  get "/about", to: "home#about"
end

class HomeController < ActionController::Base
  include Rails.application.routes.url_helpers

  def index
    render plain: "Rails app running. Metrics at http://localhost:9394/metrics"
  end

  def about
    render plain: "About page. Routes: / and /about"
  end
end

# Only run the server if this file is being executed directly
if __FILE__ == $0
  require "tempfile"

  # Create a minimal config.ru (required by Puma)
  config_ru = Tempfile.new(["config", ".ru"])
  config_ru.write("run Rack::Builder.app { run -> (env) { [404, {}, ['Not Found']] } }")
  config_ru.close

  # Write Puma configuration with the app embedded
  puma_config = Tempfile.new(["puma_config", ".rb"])
  puma_config.write(<<~PUMA_CONFIG)
    port ENV.fetch("PORT") { 3000 }

    # Activate control app (required for yabeda plugin)
    activate_control_app "unix://#{Dir.tmpdir}/pumactl.sock", no_token: true

    # Run with 4 workers to maximize contention on mmap files
    workers 4
    preload_app!

    # Expose Prometheus metrics via yabeda_prometheus plugin (uses mmap backend)
    plugin :yabeda
    plugin :yabeda_prometheus

    # Use the Rails application directly
    app do |env|
      Rails.application.call(env)
    end
  PUMA_CONFIG
  puma_config.close

  puts "=" * 60
  puts "Starting Rails server with prometheus-client-mmap"
  puts "=" * 60
  puts "HTTP server:    http://localhost:3000"
  puts "Metrics:        http://localhost:9394/metrics"
  puts "Puma workers:   4"
  puts "Routes:         / and /about"
  puts "=" * 60

  # Start Puma with the configuration
  require "puma/cli"
  cli = Puma::CLI.new(["-C", puma_config.path])
  cli.run

  # Clean up temp files on exit
  at_exit do
    config_ru.unlink
    puma_config.unlink
  end
end
