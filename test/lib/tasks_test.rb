require 'test_helper'
require 'rake'

class TasksTest < ActiveSupport::TestCase
  # Only our own task files: Rails.application.load_tasks would also reload
  # Rails' tasks, which `rails test` already loaded (constant redefinition warnings).
  setup do
    Dir[Rails.root.join('lib/tasks/*.rake')].each { |file| load file } unless Rake::Task.task_defined?('bounces:poll')
  end

  # execute, not invoke: runs the task body without its :environment
  # prerequisite (already loaded) and can run again in the next test.
  def run_task(name)
    Rake::Task[name].execute
  end

  test 'bounces:poll reports what it found' do
    Bounces::Mailbox.stub :poll!, { reports: 2, matched: 1 } do
      assert_output("2 reports, 1 matched a pending code\n") { run_task('bounces:poll') }
    end
  end

  test 'about:demo_user creates the demo account once' do
    AboutDemo.stub :create!, true do
      assert_output("demo account created\n") { run_task('about:demo_user') }
    end
    AboutDemo.stub :create!, false do
      assert_output("demo account already exists\n") { run_task('about:demo_user') }
    end
  end

  test 'bounces:poll says when the mailbox is not configured' do
    assert_output("bounce mailbox not configured\n") { run_task('bounces:poll') }
  end

  test 'statistics:sweep deletes old visit statistics' do
    swept = false
    Statistics.stub :sweep_old!, -> { swept = true } do
      run_task('statistics:sweep')
    end
    assert swept
  end

  test 'recovery_tokens:sweep deletes expired recovery tokens' do
    Authentication::RecoveryToken.stub :sweep_expired!, 3 do
      assert_output("3 expired recovery tokens deleted\n") { run_task('recovery_tokens:sweep') }
    end
  end

  test 'oauth2:sweep deletes expired token exchange records' do
    Oauth2::IdTokenGrant.create!(jti_digest: 'old', relying_party_id: 'example.com', dpop_jkt: 'a', expires_at: 1.minute.ago)
    Oauth2::IdTokenGrant.create!(jti_digest: 'new', relying_party_id: 'example.com', dpop_jkt: 'a', expires_at: 1.minute.from_now)
    Oauth2::SingleUse.create!(key_digest: 'old', expires_at: 1.minute.ago)

    assert_output("1 expired id_token grants and 1 expired single-use claims deleted\n") { run_task('oauth2:sweep') }
    assert_equal ['new'], Oauth2::IdTokenGrant.pluck(:jti_digest)
  end

  test 'trust:roll_certificates rotates the certificates' do
    rotated = false
    Trust::Certificate.stub :rotate!, -> { rotated = true } do
      run_task('trust:roll_certificates')
    end
    assert rotated
  end

  test 'csp:report summarises the reported violations' do
    assert_output("no CSP violations reported in the last 7 days\n") { run_task('csp:report') }

    CspViolation.create!(day: Date.current, directive: 'script-src-elem', blocked: 'inline', document_path: '/login', source: '', count: 3)
    CspViolation.create!(day: Date.current, directive: 'img-src', blocked: 'https://x.example', document_path: '/me', source: '/assets/a.js', count: 1)
    assert_output("     3  script-src-elem  inline  on /login\n     1  img-src  https://x.example  on /me  from /assets/a.js\n") { run_task('csp:report') }
  end
end
