# KINDE-ENV (separate Kinde development environment), D-055. Development only.
namespace :kinde do
  # After .env moves to another Kinde environment, everyone has a new Kinde ID
  # (`sub`), so GET /me would answer 409 for the existing development users.
  # Forgetting the old IDs lets the next sign-in link by verified email (SR-1,
  # the safe account-linking rule). No other column changes.
  desc "Development only: forget every user's Kinde ID, so the next sign-in links by verified email"
  task unlink_users: :environment do
    abort "kinde:unlink_users runs only in development" unless Rails.env.development?

    count = User.where.not(kinde_id: nil).update_all(kinde_id: nil, updated_at: Time.current)
    puts "#{count} development users unlinked from their old Kinde IDs"
  end

  desc "Prove that production refuses a Development sign-in (401); never prints the token"
  task env_proof: :environment do
    abort "kinde:env_proof runs only in development" unless Rails.env.development?

    print "Development app's client ID (EXPO_PUBLIC_KINDE_CLIENT_ID): "
    client_id = $stdin.gets.to_s
    print "Production address (https://dxxxx.cloudfront.net): "
    KindeEnvProof.new(client_id:, production_url: $stdin.gets.to_s).call
  rescue KindeEnvProof::Failed => e
    abort "FAIL: #{e.message}"
  end
end
