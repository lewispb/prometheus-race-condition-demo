#!/usr/bin/env ruby
# frozen_string_literal: true

#
# Aggressive Load Generator
#
# Generates high concurrent load to stress-test the Rails app and expose
# race conditions in prometheus-client-mmap histogram updates.
#
# Uses 20 concurrent threads making requests as fast as possible with no
# delays, creating maximum contention across the 4 Puma workers.
#

require "net/http"
require "uri"

CONCURRENCY = 10
BASE_URL = "http://localhost:3000"
PATHS = ["/", "/about"]

puts "=" * 60
puts "Starting aggressive load generator"
puts "=" * 60
puts "Target:             #{BASE_URL}"
puts "Concurrent threads: #{CONCURRENCY}"
puts "Request delay:      None (maximum throughput)"
puts "=" * 60
puts "Press Ctrl+C to stop"
puts

# Track statistics
request_count = 0
error_count = 0
mutex = Mutex.new

# Print stats every 5 seconds
stats_thread = Thread.new do
  loop do
    sleep 5
    mutex.synchronize do
      puts "\nStats: #{request_count} requests, #{error_count} errors"
    end
  end
end

# Create worker threads
threads = CONCURRENCY.times.map do |i|
  Thread.new do
    loop do
      path = PATHS.sample
      uri = URI.parse("#{BASE_URL}#{path}")

      begin
        Net::HTTP.get_response(uri)
        mutex.synchronize { request_count += 1 }
        print "."
      rescue => e
        mutex.synchronize { error_count += 1 }
        print "E"
      end
    end
  end
end

threads.each(&:join)
