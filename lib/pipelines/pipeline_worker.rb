# frozen_string_literal: true

require 'lowloop'
require 'observers'
require_relative 'pipeline_queue'

module Rain
  module Pipelines
    # Runs queued pipelines each second in every process on the intervals' thread so a long one delays other intervals.
    module PipelineWorker
      extend Observers

      # A tick stops claiming pipelines after this so the intervals after it still run.
      BUDGET_SECONDS = 1

      class << self
        # Starts with the first pipeline so an app without one never needs the table.
        def start
          return if @started

          @started = true
          observe Low::Loop::Interval[every_second: 1]
          observe Low::Loop::Interval[every_hour: 1]
        end

        def tick(event:)
          return PipelineQueue.prune if event.seconds == 3600

          ran = run_due(until_time: clock + BUDGET_SECONDS)
          return Low::Loop::Interval::IDLE if ran.zero?

          ran
        end

        # How many it ran before none were due or the time ran out.
        def run_due(until_time:)
          ran = 0
          while clock < until_time && (queued = PipelineQueue.claim)
            run(queued)
            ran += 1
          end
          ran
        end

        def run(queued)
          Pipelines.pipeline_named(queued.pipeline).run(steps: queued.steps, data: queued.data, attempt: queued.attempts)
          PipelineQueue.finish(queued)
        rescue StandardError => e
          PipelineQueue.fail_attempt(queued, error: "#{e.class}: #{e.message}")
        end

        private

        def clock = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      end
    end
  end
end
