# frozen_string_literal: true

module HongLing
  module Services
    # 按主机维护的令牌桶限流器。令牌桶允许多个工作线程同时处理不同主机，
    # 但同一主机的请求速率不会超过配置值，从而避免把单一站点打到限流或封禁。
    class RateLimiter
      DEFAULT_RATE = 1.0
      DEFAULT_BURST = 1

      def initialize(rate: DEFAULT_RATE, burst: DEFAULT_BURST, clock: nil, sleeper: nil)
        @rate = rate.to_f
        @burst = [burst.to_i, 1].max
        @clock = clock || -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) }
        @sleeper = sleeper || ->(seconds) { sleep(seconds) }
        @mutex = Mutex.new
        @tokens = {}
        @updated_at = {}
      end

      attr_reader :rate, :burst

      # 获取指定主机的一次请求许可；速率小于等于零表示关闭限流。
      def acquire(host)
        return true if @rate <= 0.0

        key = host.to_s.downcase
        loop do
          wait = @mutex.synchronize do
            now = @clock.call
            refill(key, now)
            if @tokens[key] >= 1.0
              @tokens[key] -= 1.0
              nil
            else
              (1.0 - @tokens[key]) / @rate
            end
          end
          return true if wait.nil?

          # 分段休眠，避免其他线程释放令牌或外部取消后仍然睡满整个周期。
          @sleeper.call([wait, 0.25].min)
        end
      end

      private

      def refill(key, now)
        if @tokens[key].nil?
          @tokens[key] = @burst.to_f
          @updated_at[key] = now
          return
        end

        elapsed = [now - @updated_at[key], 0.0].max
        @tokens[key] = [@tokens[key] + (elapsed * @rate), @burst.to_f].min
        @updated_at[key] = now
      end
    end
  end
end
