# frozen_string_literal: true

require 'json'
require 'lowloop'
require 'observers'
require 'providers'
require_relative 'pipeline_event'
require_relative 'pipeline_queue'
require_relative 'pipeline_worker'

module Rain
  module Pipelines
    class << self
      # Every subclass of Pipeline in the order they were defined.
      def pipelines = @pipelines ||= []

      # The pipeline a queued row names. Only a subclass of Pipeline is ever found so a row can't name any other class.
      def pipeline_named(name)
        pipelines.find { |pipeline| pipeline.name == name } || raise(ArgumentError, "#{name.inspect} isn't a pipeline")
      end
    end

    # Steps that run in order in one process, each given what the step before returned. `MyPipeline[:list, :save, id: 7]`
    # queues them with their data and returns. Any process runs it once. One that fails runs again from its first step so
    # steps need to be safe to run twice.
    class Pipeline
      extend Observers

      # So a pipeline can run on a schedule with "observe Interval[every_minute: 5]" and "def self.tick".
      Interval = Low::Loop::Interval
      # So a step can say what it takes with "def remit(event: PipelineEvent)".
      PipelineEvent = Pipelines::PipelineEvent

      class << self
        def [](*steps, **data)
          check_steps(steps)
          JSON.generate(data) # Raises now for data that can't be saved rather than when it runs.
          PipelineQueue.enqueue(pipeline: name, steps: steps.map(&:to_s), data:, unique_key: turn_key(steps, data))
        end

        # Runs the steps now and returns what the last one returned. The worker calls it for each one it claims.
        def run(steps:, data:, attempt: 1)
          check_steps(steps)
          pipeline = new
          steps.reduce(nil) do |value, step|
            event = PipelineEvent.new(data:, value:, step:, attempt:)
            event.record { run_step(pipeline, event) }
          end
        end

        # A step is a public method the pipeline adds so a queued row can't call one every object has.
        def steps
          public_instance_methods - Pipeline.public_instance_methods
        end

        def inherited(child)
          super
          Pipelines.pipelines << child
          PipelineWorker.start
        end

        private

        def check_steps(steps)
          raise ArgumentError, "#{name}[] needs at least one step like #{name}[:list, :save]" if steps.empty?

          missing = steps.map(&:to_sym) - self.steps
          raise ArgumentError, "#{name} has no step #{missing.map(&:inspect).join(' or ')}" if missing.any?
        end

        # A step that takes no event is called without one like the first step often is.
        def run_step(pipeline, event)
          return pipeline.send(event.step) if pipeline.method(event.step).parameters.empty?

          pipeline.send(event.step, event:)
        end

        # Keyed by its turn when a tick adds it so every process that ticked adds it once.
        def turn_key(steps, data)
          interval = Providers['low.event.pool'].event_tree_now&.root_event
          return unless interval.is_a?(Interval)

          PipelineQueue.turn_key(pipeline: name, steps:, data:, interval:)
        end
      end
    end
  end
end
