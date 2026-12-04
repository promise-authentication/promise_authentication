class Oauth2::TokenController < ApplicationController
  skip_before_action :verify_authenticity_token, only: [:exchange, :preflight]
  before_action :set_cors_headers, only: [:exchange, :preflight]

  # A sign-in makes two exchanges (one per audience). Refused requests cost
  # a signature check each; this keeps one address from sending them by
  # the thousand.
  limit_requests 'ip', to: 60, within: 1.minute, only: :exchange, page: false

  GRANT_TYPE = 'urn:ietf:params:oauth:grant-type:token-exchange'.freeze
  ID_TOKEN_TYPE = 'urn:ietf:params:oauth:token-type:id_token'.freeze
  ACCESS_TOKEN_TYPE = 'urn:ietf:params:oauth:token-type:access_token'.freeze

  def preflight
    head :no_content
  end

  # RFC 8693 token exchange: the id_token of a sign-in for a short-lived
  # access token for one audience, bound to the caller's DPoP key.
  #
  # The subject token must be an id_token Promise issued at a sign-in
  # (Oauth2::SubjectToken, Oauth2::IdTokenGrant) and can be exchanged once
  # per audience, with a proof by the device key that sign-in named in
  # `dpop_jkt`: the access token is bound to the key the person signed in
  # with, never to whatever key the caller of this endpoint brings.
  #
  # The audience must be a resource server the relying party of the sign-in
  # has registered (Authentication::RelyingParty#allowed_resource_audience?). Promise's own access tokens are never a subject token, so
  # a party that receives one cannot swap it for another audience.
  def exchange
    return if invalid_request?

    subject = Oauth2::SubjectToken.verify!(params[:subject_token])
    grant = Oauth2::IdTokenGrant.find_unexpired(subject.jti)
    return render_invalid_grant unless grant && grant.relying_party_id == subject.aud

    proof = Dpop::Proof.verify!(
      request.headers['DPoP'],
      http_method: request.method,
      http_url: token_endpoint_urls
    )
    unless grant.bound_to?(proof.jkt)
      return render_error('invalid_dpop_proof', 'not the key the sign-in was started with', status: :bad_request)
    end

    relying_party = Authentication::RelyingParty.find(grant.relying_party_id)
    if relying_party.well_known_unavailable
      return render_error('temporarily_unavailable', 'the relying party could not be reached', status: :service_unavailable)
    end
    unless relying_party.allowed_resource_audience?(params[:audience])
      return render_error('invalid_target', 'audience is not registered for the relying party', status: :bad_request)
    end

    # Last, so a request that fails any check above uses nothing up, and
    # only a caller who holds both the id_token and its key writes rows.
    proof.claim!
    unless Oauth2::SingleUse.claim!("exchange:#{subject.jti}:#{params[:audience]}", expires_at: grant.expires_at)
      Rails.logger.warn 'Token exchange refused: id_token already exchanged for this audience'
      return render_invalid_grant
    end

    access_token = Oauth2::AccessToken.issue(
      sub: subject.sub,
      audience: params[:audience],
      jkt: proof.jkt,
      client_id: grant.relying_party_id
    )

    # Every access token from here is bound to a key, so its type is
    # "DPoP" (RFC 9449 §5): a client that sent it as a plain bearer token
    # would be refused by the resource server. Never cached (RFC 6749 §5.1).
    response.set_header('Cache-Control', 'no-store')
    response.set_header('Pragma', 'no-cache')
    render json: {
      access_token: access_token,
      issued_token_type: ACCESS_TOKEN_TYPE,
      token_type: 'DPoP',
      expires_in: Oauth2::AccessToken::TTL
    }
  rescue Dpop::Proof::InvalidProof => e
    render_error('invalid_dpop_proof', e.message, status: :bad_request)
  rescue Oauth2::SubjectToken::Invalid
    render_invalid_grant
  end

  private

  # Renders the error and answers true when the request is not a token
  # exchange this endpoint serves.
  def invalid_request?
    description = invalid_request_description
    render_error('invalid_request', description, status: :bad_request) if description
    description.present?
  end

  def invalid_request_description
    return 'unsupported grant_type' unless params[:grant_type] == GRANT_TYPE
    return 'unsupported subject_token_type' unless params[:subject_token_type] == ID_TOKEN_TYPE
    return 'unsupported requested_token_type' unless [nil, ACCESS_TOKEN_TYPE].include?(params[:requested_token_type])
    return 'actor_token is not supported' if params.key?(:actor_token)
    return 'subject_token is required' unless params[:subject_token].is_a?(String) && params[:subject_token].present?
    return 'audience is required' unless params[:audience].is_a?(String) && params[:audience].present?

    nil
  end

  # The URL a proof must name in `htu`: this endpoint at Promise's public
  # address. Not the URL of the request, which follows whatever `Host` or
  # `X-Forwarded-Host` the caller sends: a proof made for another host must
  # not count here. Outside production the request's own URL is accepted
  # too (localhost ports, docker network names).
  def token_endpoint_urls
    urls = ["#{Authentication::IdToken.issuer.chomp('/')}#{request.path}"]
    urls << request.url unless Rails.env.production?
    urls
  end

  # One answer for every reason a subject token is refused: the caller
  # learns nothing about which check failed.
  def render_invalid_grant
    render_error('invalid_grant', 'subject_token is not valid', status: :bad_request)
  end

  def render_error(code, description, status:)
    render json: { error: code, error_description: description }, status: status
  end

  def set_cors_headers
    origin = request.headers['Origin']
    return if origin.blank?
    response.set_header('Access-Control-Allow-Origin', origin)
    response.set_header('Access-Control-Allow-Methods', 'POST, OPTIONS')
    response.set_header('Access-Control-Allow-Headers', 'Content-Type, DPoP, Authorization')
    response.set_header('Access-Control-Max-Age', '3600')
    response.set_header('Vary', 'Origin')
  end
end
