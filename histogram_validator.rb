#!/usr/bin/env ruby
# frozen_string_literal: true

#
# Histogram Validator
#
# Continuously validates that rails_request_duration_seconds histogram buckets
# are monotonically increasing (cumulative property).
#
# Exits immediately with diagnostic output when a race condition is detected
# where bucket values are non-monotonic.
#
# Expected buckets for rails_request_duration_seconds:
# 0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1, 2.5, 5, 10, 30, 60, 120, 300, 600, +Inf
#

require "net/http"
require "uri"

METRICS_URL = "http://localhost:9394/metrics"
EXPECTED_BUCKETS = ["0.01", "0.025", "0.05", "0.1", "0.25", "0.5", "1", "2.5", "5", "10", "30", "60", "120", "300", "600", "+Inf"]

puts "=" * 60
puts "Histogram Validator"
puts "=" * 60
puts "Monitoring: #{METRICS_URL}"
puts "Controller: HomeController#index"
puts "Buckets:    #{EXPECTED_BUCKETS.size} expected"
puts "=" * 60
puts "Checking every 1 second. Will exit on first error."
puts "✅ = Valid cumulative histogram"
puts

loop do
  begin
    uri = URI.parse(METRICS_URL)
    response = Net::HTTP.get_response(uri)

    unless response.is_a?(Net::HTTPSuccess)
      puts "\n❌ HTTP request failed: #{response.code}"
      exit 1
    end

    metrics = response.body
    histogram_lines = metrics.lines.select { |line| line.match?(/rails_request_duration_seconds_bucket/) }

    if histogram_lines.empty?
      puts "\n❌ No rails_request_duration_seconds_bucket metrics found"
      puts "Hint: Make sure rails_app.rb is running and has received requests"
      exit 1
    end

    index_metrics = histogram_lines.select do |line|
      line.include?('action="index"') &&
      line.include?('controller="HomeController"')
    end

    if index_metrics.empty?
      puts "\n❌ No metrics found for HomeController#index"
      puts "Hint: Make sure requests have been sent to http://localhost:3000/"
      exit 1
    end

    # Extract bucket values in order
    bucket_values = []
    EXPECTED_BUCKETS.each do |bucket|
      line = index_metrics.find { |l| l.include?(%{le="#{bucket}"}) }
      if line
        # Extract the value at the end of the line
        value = line.split.last.to_f
        bucket_values << value
      else
        puts "\n❌ Missing bucket: le=\"#{bucket}\""
        exit 1
      end
    end

    # Check if all buckets exist
    if bucket_values.size != EXPECTED_BUCKETS.size
      puts "\n❌ Expected #{EXPECTED_BUCKETS.size} buckets, got #{bucket_values.size}"
      exit 1
    end

    # Check if histogram is cumulative (monotonically increasing)
    # Each bucket count should be >= the previous bucket
    is_cumulative = bucket_values.each_cons(2).all? { |a, b| b >= a }

    if is_cumulative
      print "✅"
    else
      puts "\n"
      puts "=" * 60
      puts "❌ RACE CONDITION DETECTED!"
      puts "=" * 60
      puts "Histogram is not cumulative (buckets are not monotonically increasing)"
      puts
      puts "Bucket values:"
      EXPECTED_BUCKETS.each_with_index do |bucket, i|
        marker = ""
        if i > 0 && bucket_values[i] < bucket_values[i - 1]
          marker = " ⚠️  NON-MONOTONIC (decreased from #{bucket_values[i - 1]})"
        end
        puts "  le=#{bucket.rjust(6)}: #{bucket_values[i]}#{marker}"
      end
      puts
      puts "This indicates concurrent workers are experiencing read-modify-write"
      puts "conflicts when updating the prometheus mmap histogram buckets."
      puts "=" * 60
      exit 1
    end

  rescue => e
    puts "\n❌ Error: #{e.message}"
    puts e.backtrace.first(3)
    exit 1
  end

  sleep 1
end
