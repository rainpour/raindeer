# frozen_string_literal: true

require_relative '../router/http'
require_relative '../router/events/receive_event'
require_relative '../router/events/route_event'
require_relative '../router/events/wildcard_event'
require_relative '../translations/translations'
require 'lowloop'
require_relative '../pipelines/pipeline'

class LowNode
  include Rain::HTTP
  include Rain::Events
  # So a node can run code periodically with "observe Interval[every_minute: 5]" and "def tick".
  Interval = Low::Loop::Interval
  # So a node can translate text it's given, like a title, with "Translations.translate(title)".
  Translations = Rain::Translations
end

# So an app can define steps to run later with "class OrderPipeline < Pipeline".
Pipeline = Rain::Pipelines::Pipeline
