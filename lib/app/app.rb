# frozen_string_literal: true

module Rain
  # The app folder. While debugging it's loaded again whenever one of its files is saved, added or deleted, and the
  # framework and gems stay loaded. Only the app's classes go, with the observers, routes and cached components they added.
  class App
    MODULE_NAME = Module.instance_method(:name)

    @lock = Thread::Mutex.new
    @changed = Thread::ConditionVariable.new
    @serving = 0
    @reloading = false

    class << self
      attr_accessor :watching

      # Runs a request or an interval's job once any reload under way is done, so neither sees the app half loaded.
      def serving
        return yield unless watching

        @lock.synchronize do
          @changed.wait(@lock) while @reloading
          @serving += 1
        end
        begin
          yield
        ensure
          @lock.synchronize do
            @serving -= 1
            @changed.broadcast
          end
        end
      end

      # Waits for the requests and jobs under way to finish then holds new ones back until the block's done.
      def reloading
        @lock.synchronize do
          @changed.wait(@lock) while @reloading
          @reloading = true
          @changed.wait(@lock) while @serving.positive?
        end
        yield
      ensure
        @lock.synchronize do
          @reloading = false
          @changed.broadcast
        end
      end
    end

    # An interval's job runs on a thread of its own, so it waits for a reload as a request does.
    module ServingTicks
      def tick(...)
        App.serving { super }
      end
    end

    def initialize(path:)
      @path = path
      # The routes there are before the app loads, like the system pages', which stay when it loads again.
      @framework_routes = Providers['rain.router'].routes.keys
    end

    def load
      metadata = dirload(@path)
      return unless Dir.exist?(File.expand_path('pages', @path))

      Providers.define('rain.pages', eager: true) do
        require_relative '../pages/pages'
        Rain::Pages.new(metadata:)
      end
    end

    def reload
      App.reloading do
        names = Dirload.unload(@path)
        Observers.clear { |object| app_object?(object, names) }
        Providers['rain.router'].keep_routes(@framework_routes)
        Antlers::ComponentCache.clear
        load
      ensure
        Lowkey.clear
      end
    end

    # Reloads in the background until the process exits. An error is shown and the next save tries again.
    def watch
      require 'listen'

      LowNode.singleton_class.prepend(ServingTicks)
      App.watching = true
      Listen.to(@path) { reload_and_report }.start
    end

    private

    def reload_and_report
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      reload
      puts format('Reloaded the app in %.2fs', Process.clock_gettime(Process::CLOCK_MONOTONIC) - started)
    rescue ScriptError, StandardError => e
      puts "The app couldn't be reloaded: #{e.message}\n#{e.backtrace&.first}"
    end

    # Whether an observer or a key is one of the app's classes or modules or made from one.
    def app_object?(object, names)
      # Module#name itself, as an app class can define its own "name".
      name = MODULE_NAME.bind_call(object.is_a?(Module) ? object : object.class).to_s
      names.any? { |app_name| name == app_name || name.start_with?("#{app_name}::") }
    end
  end
end
