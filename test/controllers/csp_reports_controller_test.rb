require 'test_helper'

class CspReportsControllerTest < ActionDispatch::IntegrationTest
  def report(overrides = {})
    { 'csp-report' => {
      'document-uri' => 'https://promiseauthentication.org/verify_password?email=someone%40example.com',
      'violated-directive' => 'script-src-elem',
      'effective-directive' => 'script-src-elem',
      'blocked-uri' => 'https://cdn.evil.example/x.js?user=someone%40example.com',
      'source-file' => 'https://promiseauthentication.org/assets/application.js?v=1'
    }.merge(overrides) }.to_json
  end

  def post_report(body)
    post csp_reports_path, params: body, headers: { 'Content-Type' => 'application/csp-report' }
  end

  test 'counts a reported violation without query strings' do
    post_report(report)
    post_report(report)

    assert_response :no_content
    violation = CspViolation.sole
    assert_equal 2, violation.count
    assert_equal 'script-src-elem', violation.directive
    assert_equal 'https://cdn.evil.example', violation.blocked
    assert_equal 'promiseauthentication.org/verify_password', violation.document_path
    assert_equal 'promiseauthentication.org/assets/application.js', violation.source
    assert_no_match(/example\.com|someone/, CspViolation.pluck(:blocked, :document_path, :source).join)
  end

  test 'keeps keywords like inline as they are and falls back to violated-directive' do
    post_report(report('blocked-uri' => 'inline', 'effective-directive' => nil, 'violated-directive' => "script-src 'self'"))

    assert_equal %w[script-src inline], CspViolation.sole.slice(:directive, :blocked).values
  end

  test 'ignores junk' do
    post csp_reports_path, params: 'not json', headers: { 'Content-Type' => 'application/csp-report' }
    assert_response :bad_request

    post_report({ 'something' => 'else' }.to_json)
    post_report(report('effective-directive' => '', 'violated-directive' => ''))
    assert_response :no_content
    assert_equal 0, CspViolation.count
  end

  test 'unparseable URIs are stored as invalid' do
    post_report(report('blocked-uri' => 'http://bad uri', 'document-uri' => 'http://bad uri'))

    assert_equal %w[invalid invalid], CspViolation.sole.slice(:blocked, :document_path).values
  end

  test 'stops adding rows for the day beyond the cap' do
    CspViolation.stub(:max_rows_per_day, 1) do
      post_report(report('blocked-uri' => 'https://one.example/'))
      post_report(report('blocked-uri' => 'https://two.example/'))
    end

    assert_equal ['https://one.example'], CspViolation.pluck(:blocked)
  end

  test 'a concurrent insert of the same row is counted, not lost' do
    real_create = CspViolation.method(:create!)
    racing = lambda do |attributes|
      real_create.call(attributes) # the other request won the race
      raise ActiveRecord::RecordNotUnique
    end

    CspViolation.stub :create!, racing do
      CspViolation.record!('effective-directive' => 'img-src', 'blocked-uri' => 'data', 'document-uri' => '/')
    end
    assert_equal 2, CspViolation.sole.count
  end
end
