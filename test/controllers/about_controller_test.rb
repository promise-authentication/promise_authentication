require 'test_helper'

class AboutControllerTest < ActionDispatch::IntegrationTest
  test 'there is no /about/open page that shows the latest visit and sign-in' do
    get '/about/open'

    assert_response :not_found
  end

  test 'privacy policy is served at /privacy' do
    get '/privacy'

    assert_response :success
    assert_includes response.body, 'Privacy Policy'
  end

  test 'the organisation page lists the members of the association' do
    get '/about/organisation'

    assert_response :success
    assert_select 'a[href="https://oase.app"]', 'Oase'
    assert_select 'a[href="https://zensocial.app"]', 'Zen Social'
  end

  test 'the comparison table lists every provider' do
    get '/about/comparison'

    assert_response :success
    %w[Promise OpenID Google Auth0].each { |provider| assert_includes response.body, provider }
  end

  def with_demo_password(password = 'demo-secret', &block)
    old = ENV['PROMISE_PASSWORD_FOR_TEST_USER']
    ENV['PROMISE_PASSWORD_FOR_TEST_USER'] = password
    yield
  ensure
    ENV['PROMISE_PASSWORD_FOR_TEST_USER'] = old
  end

  test 'the data page shows what is stored for the demo account and writes nothing' do
    with_demo_password do
      AboutDemo.create!
      counts = -> { [RailsEventStoreActiveRecord::Event.count, Statistics::SignInEvent.count, Ahoy::Event.count] }
      before = counts.call

      get '/about/data'
      get '/about/data'

      assert_response :success
      assert_includes response.body, AboutDemo::EMAIL
      assert_equal before, counts.call
    end
  end

  test 'the data page says so when the demo account is missing or its password is wrong' do
    with_demo_password do
      get '/about/data'
      assert_response :service_unavailable

      AboutDemo.create!
      with_demo_password('wrong') { get '/about/data' }
      assert_response :service_unavailable
    end
  end

  test 'there is no default password for the demo account' do
    with_demo_password(nil) do
      assert_raises(KeyError) { AboutDemo.password }
    end
  end
end
