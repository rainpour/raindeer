# frozen_string_literal: true

require 'observers'
require 'lowevent'

require_relative '../../../lib/router/http'
require_relative '../../../lib/router/router'
require_relative '../../factories/request_factory'

include Rain::HTTP

RSpec.describe Rain::Router do
  subject(:router) { described_class.new }

  before do
    Observers::Keys.reset
  end

  describe '#keep_routes' do
    it 'forgets every route but the ones kept, like the app routes when it loads again' do
      router.route '/system'
      router.route '/about'

      router.keep_routes(['/system'])

      expect(router.routes.keys).to eq(['/system'])
      expect(router.trie.root_path_node.nodes.keys).to eq(%w[s])
    end
  end

  describe '#route' do
    context 'with path' do
      it 'creates wildcard route' do
        router.route '/*'

        expect(router.routes['/*']).to have_attributes(path: '/*', verbs: Rain::HTTP::VERBS)
      end

      it 'creates combinatorial routes' do
        router.route '/users' do
          router.route '/:id'
        end

        expect(router.routes['/users']).to have_attributes(path: '/users', verbs: Rain::HTTP::VERBS)
        expect(router.routes['/users/:id']).to have_attributes(path: '/users/:id', verbs: Rain::HTTP::VERBS)
      end
    end

    context 'with verb => path' do
      it 'creates GET wildcard route' do
        router.route GET => '/*'

        expect(router.routes['/*']).to have_attributes(path: '/*', verbs: [:get])
      end

      it 'creates GET/POST combinatorial routes without mixing up HTTP Verbs' do
        router.route [GET, POST] => '/users' do
          router.route GET => '/:id'
        end

        expect(router.routes['/users']).to have_attributes(path: '/users', verbs: [:get, :post])
        expect(router.routes['/users/:id']).to have_attributes(path: '/users/:id', verbs: [:get])
      end
    end

    context 'with verb method' do
      it 'creates a route for each HTTP verb' do
        Rain::HTTP::VERBS.each { |verb| router.public_send(verb, "/#{verb}") }

        expect(Rain::HTTP::VERBS.map { |verb| router.routes["/#{verb}"].verbs }).to eq(Rain::HTTP::VERBS.map { [it] })
      end
    end
  end

  describe '#request' do
    let(:request_event) { Low::Events::RequestEvent.new(request:) }

    context 'with "/*" route' do
      let(:request) { Low::Support::RequestFactory.request(path: '/anything') }

      before do
        router.route '/*'
      end

      context 'with "/*" observer' do
        before do
          class WildcardObserver
            include Observers
            observe '/*'
          end

          allow(WildcardObserver).to receive(:render).and_return('mock response')
        end

        it 'triggers wildcard event on observer' do
          expect(router.request(event: request_event)).to be('mock response')
          expect(WildcardObserver).to have_received(:render).with({ event: an_instance_of(Rain::Events::WildcardEvent) })
        end

        it "lists what observes '/*' as the wildcard event's observers" do
          expect(Rain::Events::WildcardEvent.observers.to_a.map(&:object)).to include(WildcardObserver)
        end

        context 'with a form' do
          let(:request) do
            Low::Support::RequestFactory.request(path: '/anything', verb: 'POST', body: 'nose=red')
                                        .tap { it.headers.add('content-type', 'application/x-www-form-urlencoded') }
          end

          before { allow(WildcardObserver).to receive(:receive) { |event:| event.body } }

          it 'receives the form on the observer' do
            expect(router.request(event: request_event)).to eq({ nose: 'red' })
          end
        end

        context 'with translations' do
          let(:request) do
            Low::Support::RequestFactory.request(path: '/anything').tap { it.headers.add('accept-language', 'es-MX, en;q=0.8') }
          end

          before do
            Antlers::Translations.load({ es: { 'Hello' => 'Hola' } })
            allow(WildcardObserver).to receive(:render) { Antlers::Translations.translate('Hello') }
          end

          after { Antlers::Translations.load({}) }

          it 'renders in the requested locale' do
            expect(router.request(event: request_event)).to eq('Hola')
            expect(Antlers::Translations.locale).to be_nil
          end

          context 'with a response' do
            let(:response) { Protocol::HTTP::Response[200, Protocol::HTTP::Headers.new, ['Hola']] }

            before do
              allow(WildcardObserver).to receive(:render).and_return(Low::Events::ResponseEvent.new(response:))
            end

            it 'varies the response by Accept-Language' do
              router.request(event: request_event)

              expect(response.headers['vary']).to include('accept-language')
            end

            it 'sets the picked language as the Content-Language' do
              router.request(event: request_event)

              expect(response.headers['content-language']).to eq(['es'])
            end

            it 'keeps a Content-Language the response already set' do
              response.headers.add('content-language', 'es-MX')
              router.request(event: request_event)

              expect(response.headers['content-language']).to eq(['es-MX'])
            end

            it "doesn't add language headers without translations" do
              Antlers::Translations.load({})
              router.request(event: request_event)

              expect(response.headers['vary']).to be_nil
              expect(response.headers['content-language']).to be_nil
            end
          end
        end
      end
    end

    context 'with "/users" observer' do
      let(:request) { Low::Support::RequestFactory.request(path: '/users') }

      before do
        class UsersObserver
          include Observers
          observe '/users'
          observe Low::Types::Status[404]
        end

        allow(UsersObserver).to receive(:render).and_return(true)
      end

      context 'with "/users" route' do
        before do
          router.route '/users'
        end

        it 'triggers route event on observer' do
          router.request(event: request_event)
          expect(UsersObserver).to have_received(:render).with({ event: an_instance_of(Rain::Events::RouteEvent) })
        end
      end

      context 'without /users route' do
        let(:request) { Low::Support::RequestFactory.request(path: '/missing-path') }

        it 'triggers status event on observer' do
          router.request(event: request_event)
          expect(UsersObserver).to have_received(:render).with({ event: an_instance_of(Low::Events::StatusEvent) })
        end
      end
    end

    context 'with a static route next to a :param route' do
      let(:request) { Low::Support::RequestFactory.request(path: '/posts/drafts/7') }

      before do
        class PostObserver
          include Observers
          observe '/posts/:id'
        end

        class DraftObserver
          include Observers
          observe '/posts/drafts/:id'
        end

        allow(PostObserver).to receive_messages(render: 'post', side_effect: nil)
        allow(DraftObserver).to receive(:render).and_return('draft')

        router.route '/posts/:id'
        router.route '/posts/drafts/:id'
      end

      it 'responds with the static route, with its own params' do
        expect(router.request(event: request_event)).to eq('draft')
        expect(DraftObserver).to have_received(:render).with({ event: having_attributes(params: { id: '7' }) })
      end

      it "doesn't trigger the :param route" do
        router.request(event: request_event)
        expect(PostObserver).not_to have_received(:render)
        expect(PostObserver).not_to have_received(:side_effect)
      end
    end
  end

  describe "a parent route's side_effect" do
    let(:request_event) { Low::Events::RequestEvent.new(request: Low::Support::RequestFactory.request(path: '/posts/7')) }

    def observer_class(path, handles:)
      Class.new do
        include Observers
        observe path
        define_singleton_method(:handles?) { |action| handles.include?(action) } unless handles.nil?
      end
    end

    let(:post_node) { observer_class('/posts/:id', handles: [:render]) }

    before do
      allow(post_node).to receive(:render).and_return('post')
      router.route '/posts'
      router.route '/posts/:id'
    end

    it "isn't given to a node without one" do
      posts_node = observer_class('/posts', handles: [:render])
      allow(posts_node).to receive(:side_effect)

      expect(router.request(event: request_event)).to eq('post')
      expect(posts_node).not_to have_received(:side_effect)
    end

    it 'is given to a node with one' do
      posts_node = observer_class('/posts', handles: %i[render side_effect])
      allow(posts_node).to receive(:side_effect)

      router.request(event: request_event)
      expect(posts_node).to have_received(:side_effect)
    end

    it "is given to an observer that can't say" do
      posts_observer = observer_class('/posts', handles: nil)
      allow(posts_observer).to receive(:side_effect)

      router.request(event: request_event)
      expect(posts_observer).to have_received(:side_effect)
    end
  end
end
