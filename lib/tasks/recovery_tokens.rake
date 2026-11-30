namespace :recovery_tokens do
  desc "Delete recovery tokens older than Authentication::RecoveryToken::LIFETIME"
  task sweep: [:environment] do
    puts "#{Authentication::RecoveryToken.sweep_expired!} expired recovery tokens deleted"
  end
end
