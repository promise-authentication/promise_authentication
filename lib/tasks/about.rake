namespace :about do
  desc "Create the demo account /about/data shows (needs PROMISE_PASSWORD_FOR_TEST_USER)"
  task demo_user: [:environment] do
    puts AboutDemo.create! ? 'demo account created' : 'demo account already exists'
  end
end
