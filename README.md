# Prometheus Histogram Race Condition Demo

This demo reproduces a race condition in prometheus-client-mmap histograms under concurrent load in multi-process environments (Puma workers).

## The Problem

When multiple Puma workers concurrently update histogram buckets in prometheus-client-mmap, a race condition can occur:

1. Worker A reads bucket value (e.g., 100)
2. Worker B reads bucket value (100)
3. Worker B increments and writes (101)
4. Worker A increments and writes (101) - overwrites B's update!

This causes bucket values to become non-monotonic, violating the cumulative histogram property where each bucket should have a value >= the previous bucket.

## Example Output

```
============================================================
❌ RACE CONDITION DETECTED!
============================================================
Histogram is not cumulative (buckets are not monotonically increasing)

Bucket values:
  le=  0.01: 61774.0
  le= 0.025: 61775.0
  le=  0.05: 61775.0
  le=   0.1: 61776.0
  le=  0.25: 61776.0
  le=   0.5: 61775.0 ⚠  NON-MONOTONIC (decreased from 61776.0)
  le=     1: 61775.0
  le=   2.5: 61775.0
  le=     5: 61775.0
  le=    10: 61775.0
  le=    30: 61775.0
  le=    60: 61775.0
  le=   120: 61775.0
  le=   300: 61775.0
  le=   600: 61775.0
  le=  +Inf: 61776.0

This indicates concurrent workers are experiencing read-modify-write
conflicts when updating the prometheus mmap histogram buckets.
============================================================
```

## Files

- `rails_app.rb` - Single-file Rails app with Puma (4 workers), yabeda-rails metrics, and prometheus-client-mmap
- `load_generator.rb` - Aggressive load generator (10 concurrent threads)
- `histogram_validator.rb` - Continuously validates histogram is cumulative, exits on failure

## Usage

Terminal 1 - Start the app:
```bash
ruby rails_app.rb
```

Terminal 2 - Generate load:
```bash
ruby load_generator.rb
```

Terminal 3 - Monitor for race condition:
```bash
ruby histogram_validator.rb
```

The validator will print ✅ while histograms are valid, or exit with an error when it detects non-cumulative buckets.

## Configuration

The app runs with:
- 4 Puma workers (preload_app enabled)
- Rails with yabeda-rails middleware
- prometheus-client-mmap for metrics aggregation
- Port 3000 for HTTP, port 9394 for metrics

Load generator uses:
- 20 concurrent threads
- No delays between requests
- Alternates between / and /about endpoints
