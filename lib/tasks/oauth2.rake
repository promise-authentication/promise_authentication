namespace :oauth2 do
  desc "Delete expired token exchange records (id_token grants, single-use claims)"
  task sweep: [:environment] do
    grants = Oauth2::IdTokenGrant.sweep_expired!
    claims = Oauth2::SingleUse.sweep_expired!
    puts "#{grants} expired id_token grants and #{claims} expired single-use claims deleted"
  end
end
