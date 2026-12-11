# frozen_string_literal: true

require 'trees'
require_relative 'static'
require_relative 'template'
require_relative 'switch'

module Rain
  module CLI
    extend Trees

    line('new :app_name') do |app_name|
      summary { 'Generates a Raindeer application with the specified name.' }
      execute { Template.generate(app_name:) }
    end

    line('server') do
      summary { 'Starts a Raindeer application. Once run visit http://127.0.0.1:4133' }
      execute { system('bin/server') }
    end

    line('build') do
      summary { 'Exports your static site at "app/pages" to the "build" folder.' }
      execute { Static.build(application_path: Dir.pwd) }
    end

    line('switch fill') do |period: nil, count: '1'|
      summary { 'Makes puzzles for the dead man\'s switch in the background, like "--period 2w --count 3". A month by default.' }
      execute do
        Switch.fill(period: switch_option(:period, period), count: Integer(count, 10),
                    iterations_per_second: switch_option(:iterations_per_second, nil))
      end
    end

    line('switch build') do |period: nil, path: nil, host: nil|
      summary { 'Locks the secrets in "switch" behind a puzzle from the pool and writes its files to "public/switch".' }
      execute do
        Switch.build(application_path: Dir.pwd, period: switch_option(:period, period), path: switch_option(:path, path),
                     host: switch_option(:host, host), iterations_per_second: switch_option(:iterations_per_second, nil))
      end
    end

    line('switch speed') do
      summary { 'Shows how many iterations a second one core runs to calibrate "iterations_per_second" in the switch config.' }
      execute { Switch.speed }
    end

    line('switch solve :link') do |link, output: 'switch-secrets'|
      summary { 'Follows a dead man\'s switch link on this computer\'s cores and writes its secrets to a folder.' }
      execute { Switch.solve(link:, output_path: output) }
    end

    # A switch option from its flag or from "switch:" in config/config.yaml.
    def self.switch_option(name, flag)
      return flag if flag

      config_path = File.expand_path('config/config.yaml', Dir.pwd)
      option = Rain::ConfigLoader.load(config_path).switch&.dig(name) if File.exist?(config_path)
      option || Switch::DEFAULTS[name]
    end
  end
end
