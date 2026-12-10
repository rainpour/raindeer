# frozen_string_literal: true

require 'lowevent'

module Rain
  module Pipelines
    # What a step is given: the data it was queued with, what the step before it returned and which attempt this is.
    class PipelineEvent < Low::Event
      attr_reader :data, :value, :step, :attempt

      def initialize(data:, value:, step:, attempt:)
        super(key: PipelineEvent, action: step)

        @data = data
        @value = value
        @step = step
        @attempt = attempt
      end
    end
  end
end
