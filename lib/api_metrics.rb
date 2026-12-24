# frozen_string_literal: true

require "prometheus/client"
require "prometheus/client/formats/text"

# Holds the Prometheus registry for web process metrics, reported to
# VictoriaMetrics by MetricsReporter. Request latencies are recorded by
# ApiMetricsMiddleware, and cache uploads by the runtime commitCache route.
module ApiMetrics
  DURATION_BUCKETS = [0.005, 0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1, 2.5, 5, 10, 30, 60].freeze
  CACHE_UPLOAD_SIZE_BUCKETS = [1, 10, 50, 100, 250, 500, 1024, 2048, 5120, 10240].map { it * 1024 * 1024 }.freeze
  CACHE_UPLOAD_DURATION_BUCKETS = [1, 2.5, 5, 10, 20, 30, 60, 120, 300, 600, 1800, 3600].freeze
  CACHE_UPLOAD_SPEED_BUCKETS = [0.25, 0.5, 1, 2.5, 5, 10, 25, 50, 100, 250, 500].map { it * 1024 * 1024 }.freeze

  def initialize(store_dir: Config.api_metrics_store_dir)
    # The file store exists to aggregate samples across forked puma workers,
    # so claim it exactly when forking is on. Only the web process may own
    # it: on deployments that share environment variables across process
    # types, respirate and monitor also see WEB_CONCURRENCY and must not
    # wipe or claim the store.
    if ENV["WEB_CONCURRENCY"] && ENV["PROCESS_TYPE"] == "web"
      require "prometheus/client/data_stores/direct_file_store"
      # Stale files from a previous process would double-count after restart.
      Dir[File.join(store_dir, "*.bin")].each { File.unlink(it) }
      Prometheus::Client.config.data_store = Prometheus::Client::DataStores::DirectFileStore.new(dir: store_dir)
    end

    @registry = Prometheus::Client::Registry.new
    @request_duration = @registry.histogram(
      :http_request_duration_seconds,
      docstring: "The HTTP request latencies in seconds.",
      labels: [:handler, :method, :code],
      buckets: DURATION_BUCKETS,
    )
    @cache_upload_size = @registry.histogram(
      :github_cache_upload_size_bytes,
      docstring: "Size of committed GitHub cache entries.",
      buckets: CACHE_UPLOAD_SIZE_BUCKETS,
    )
    @cache_upload_duration = @registry.histogram(
      :github_cache_upload_duration_seconds,
      docstring: "Time from reserving to committing a GitHub cache entry.",
      buckets: CACHE_UPLOAD_DURATION_BUCKETS,
    )
    @cache_upload_speed = @registry.histogram(
      :github_cache_upload_speed_bytes_per_second,
      docstring: "Size of a committed GitHub cache entry divided by the time from reserving to committing it.",
      buckets: CACHE_UPLOAD_SPEED_BUCKETS,
    )
  end

  attr_reader :request_duration, :cache_upload_size, :cache_upload_duration, :cache_upload_speed

  def observe(handler:, method:, code:, duration:)
    @request_duration.observe(duration, labels: {handler:, method:, code:})
  end

  def observe_cache_upload(size:, duration:)
    @cache_upload_size.observe(size)
    @cache_upload_duration.observe(duration)
    # Clock skew between the database and the web process can make a quick upload non-positive.
    @cache_upload_speed.observe(size / duration) if duration.positive?
  rescue => e
    # Telemetry is best-effort: never fail a commit that already succeeded.
    Clog.emit("cache upload metrics record failed", Util.exception_to_hash(e))
  end

  def render
    Prometheus::Client::Formats::Text.marshal(@registry)
  end

  extend self

  initialize
end
