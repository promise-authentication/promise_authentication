# promise_authentication

## Deploying

- Production is Heroku (`promise-auth-production`, EU region). There is **no
  auto-deploy from GitHub** — merging to main does not ship. Deploy manually with
  `git push p main` (`p` = `https://git.heroku.com/promise-auth-production.git`);
  the release phase runs `rails db:migrate`. Verify with
  `heroku releases -a promise-auth-production`, roll back with `heroku rollback`.
- Recurring jobs run via the Heroku Scheduler add-on (no CLI/API for its job list —
  manage via `heroku addons:open scheduler -a promise-auth-production`). Expected
  entries: `rake trust:roll_certificates`, daily `rake statistics:sweep`
  (6-month visit-statistics retention promised by /privacy) and daily
  `rake recovery_tokens:sweep` (recovery links expire after 24 hours; the sweep
  only removes the dead rows, expiry is enforced on lookup).

## Key registry (off-site recovery keys)

`Trust::KeyPair` talks to promise_key_registry (Heroku `key-registry-production`).
`PROMISE_KEY_REGISTRY_API_ROOT` is the registry's base URL and
`PROMISE_KEY_REGISTRY_API_SECRET` its secret, sent as `Authorization: Bearer`.
The secret used to be in the URL (`…/api/<secret>`), which logged it on every
request; the registry no longer accepts that (switched 2026-11-30). In dev the
registry's `API_SECRET` is `secret` (its docker-compose.yml).

Rotating the secret (both apps at once; the value is never printed):
`S=$(openssl rand -hex 32); heroku config:set API_SECRET=$S -a key-registry-production >/dev/null && heroku config:set PROMISE_KEY_REGISTRY_API_SECRET=$S -a promise-auth-production >/dev/null; unset S`.
Registration and recovery fail for the ~20 s between the two restarts.

## Bounce detection for the verification mail

The verify_email page tells the user when "Bekræft din e-mail" bounced (see
`app/models/bounces.rb`). Two sources, each a no-op until its config vars are set:

- **Scaleway activity** (rejections our SMTP provider saw itself: unknown mailbox,
  full, blocklisted): `SCALEWAY_TEM_SECRET_KEY` + `SCALEWAY_TEM_PROJECT_ID`
  (optional `SCALEWAY_TEM_REGION`, default `fr-par`). The page's status poll looks
  the mail up by recipient, throttled to every 10 s per code.
- **Bounce mailbox** (asynchronous non-delivery reports, e.g. a forwarding mailbox
  that accepted the mail and then failed to pass it on — Scaleway never sees those):
  `PROMISE_BOUNCE_ADDRESS` (e.g. `bounces@promiseauthentication.org`) becomes the
  envelope sender / Return-Path of the verification mail, and
  `PROMISE_BOUNCE_IMAP_HOST`/`_USERNAME`/`_PASSWORD` (`_PORT`, default 993) is the
  IMAP mailbox that address lands in. The status poll reads it at most every 30 s
  across all users; `rake bounces:poll` does the same from the shell / Heroku
  Scheduler. **The mailbox must be dedicated to bounces:** every delivery report is
  deleted after reading (it holds an address we promised not to keep), other mail is
  marked seen and left alone.
- Reports are matched by the `X-Promise-Verification` token header the mail went out
  with; reports without it fall back to the hashed recipient. Only a reason category
  (`mailbox_not_found`, `mailbox_full`, `rejected`, `other`) is stored on the code.
- Verified 2026-10-22 (one-off `heroku run` sending to a real inbox): Scaleway SMTP
  accepts `MAIL FROM bounces@` with `From: hello@`; the received mail shows
  `Return-Path: <bounces@…>`, `spf=pass` for bounces@, `dmarc=pass` and the
  `X-Promise-Verification` header. Note Scaleway adds `X-Scw-Tem-Message-Id` to the
  outgoing mail — that is the id of the email in its activity API, but it is only
  visible to the recipient, not returned to the SMTP sender.
- To preview the page states locally, create a code and mark it:
  `EmailVerificationCode.create!(id: Authentication::HashedEmail.from_cleartext(email), code: 'ab7k').mark_bounced!('rejected')`,
  then open `/registrations/verify_email?email=<email>`.

## Tests and coverage

- `bin/rails test` measures coverage (SimpleCov, report in `coverage/index.html`).
  CI fails below **100% line coverage** (only when `CI` is set, so a single test
  file locally still passes). New code needs tests; unreachable code gets
  removed rather than excluded.
- Coverage starts in `config/boot.rb` (for `rails test`) via
  `test/start_coverage.rb`, not just in `test_helper`: `test:prepare` runs
  `tailwindcss:build`, which depends on `:environment`, so the app is booted
  before `test_helper` loads. SimpleCov's fork handling is off for the same
  reason: it would restart Coverage in each parallel worker and drop every
  file loaded at boot.
- Partial runs merge into the previous result set for 10 min. `rm -rf coverage`
  before trusting a number.

## Visual regression check

For dependency updates and other changes that should not change any page:
run the base and the branch side by side and compare screenshots pixel by pixel.

1. `git worktree add --detach ../promise_authentication-baseline origin/main`;
   in each checkout: `yarn install && yarn build && RAILS_ENV=development bin/rails tailwindcss:build db:prepare`
   and `bin/rails runner "Trust::Certificate.rotate!"`.
2. Seed identical data in both (fixed unique colour, a pending code with a shared
   timestamp): `SEED_AT=$(date -u +%Y-%m-%dT%H:%M:00Z)` then
   `SEED_AT=$SEED_AT PROMISE_KEY_REGISTRY_API_ROOT=http://localhost:3004 PROMISE_KEY_REGISTRY_API_SECRET=secret bin/rails runner script/visual/seed.rb`.
3. Start each with `PROMISE_KEY_REGISTRY_API_ROOT=http://localhost:3004 PROMISE_KEY_REGISTRY_API_SECRET=secret bin/rails server -p 4001`
   (resp. 4002). kms from `../promise_key_registry` is reachable on localhost:3004.
   If seeding fails with `ActiveResource::ResourceNotFound` (404 on
   `POST /key_pairs.json`), the kms checkout predates the header secret: pull
   `../promise_key_registry` (main) and restart its container. The old
   `…/api/secret` path form no longer exists in the registry.
4. `node script/visual/shoot.mjs http://localhost:4001 /tmp/before` (and 4002 →
   after). Headless Chrome over CDP with Node's built-in WebSocket, no npm deps.
   Desktop + mobile, public and signed-in pages, animations finished.
5. `compare -metric AE before/x.png after/x.png diff.png` (ImageMagick) per file.

Known noise: `/about/open` prints the port (`localhost:4001` vs `4002`), and
`verify_human` differs run to run even against the same server (Turnstile loads
async). Shoot the same server twice to tell noise from change.

## Token exchange (`/oauth2/token`, DPoP)

RFC 8693 exchange of the id_token of a sign-in for a 120-second access token for
one resource server, bound to the app's device key (RFC 9449, `cnf.jkt`). Promise
issues no refresh tokens. The rules, each with attack tests in
`test/integration/token_exchange_attacks_test.rb`:

- **Sign-in names the key.** The client adds `dpop_jkt=<RFC 7638 SHA-256 thumbprint>`
  to the login URL (`/a/<client_id>?...&dpop_jkt=...`, RFC 9449 §10). It travels
  with `login_configuration` and is stored with the id_token's grant
  (`Oauth2::IdTokenGrant`). No `dpop_jkt`, no grant: that id_token works at the
  relying party as always and cannot be exchanged. The id_token itself is unchanged.
- **Subject token = that id_token only** (`Oauth2::SubjectToken`): a grant must
  exist, no `typ` other than an id_token's, no `cnf`, `exp` required. Promise's own
  access tokens (`typ: at+jwt`) are never a subject token.
- **Proof by the key of the sign-in**, `htu` = `PROMISE_ISSUER` + `/oauth2/token`
  (outside production the request's own URL too).
- **Audience**: listed in the party's promise.json as `resource_audiences` *and* an
  `https` URL on the party's own domain or a subdomain. Never a relying party id.
- **Once per id_token and audience**, and each proof once (`Oauth2::SingleUse`,
  unique index in the database, shared by all dynos).
- Answer: `token_type: "DPoP"`. Errors: `invalid_request`, `invalid_grant` (one
  text for every reason), `invalid_dpop_proof`, `invalid_target`, 503
  `temporarily_unavailable` (promise.json unreachable), 429.

Deploy order when a relying party starts using it: **Promise first, then the
party's promise.json.** Promise before 2026-12-04 raised on any promise.json key
it did not know, so adding `resource_audiences` while an old Promise is live
breaks every sign-in at that party. (Since then unknown keys are ignored.)

What is kept, and for how long: `oauth2_id_token_grants` (digest of the `jti`,
relying party id, the thumbprint) and `oauth2_single_uses` (digests) live as long
as the id_token (10 min) resp. a proof (2 min); every new row sweeps the expired
ones, `rake oauth2:sweep` does the same from the shell. The thumbprint identifies
a device: it is filtered from request logs (`:jkt` in `filter_parameters`), from
Airbrake (`/dpop/`, `/jkt/`), from `#inspect`, and stripped from Ahoy's
`landing_page`/`referrer` (`config/initializers/ahoy.rb`);
`test/integration/dpop_privacy_test.rb` pins this down. Not in our hands: Heroku's
router logs the request path with its query, so `dpop_jkt` is in the router log
line of the login request (like the client IP, see `scrub_request_logs.rb`).

## Rate limits

- Declared per controller with `limit_requests` (`app/controllers/concerns/rate_limit_concern.rb`,
  a thin wrapper around Rails' `rate_limit`). Counters live in `Rails.cache` — memory_store,
  so per dyno and emptied by every deploy/restart; move to a shared store (Redis/Solid
  Cache) before running more than one web dyno.
- Buckets are the client IP (`request.remote_ip`, correct behind Heroku's router) or the
  hashed e-mail (`Authentication::HashedEmail`), never the cleartext address. A hit logs
  `Rate limit hit: <controller>/<name>` and an Ahoy `rate_limited` event, once per window.
- The test env's cache is a null store; `test_helper` gives every test a fresh MemoryStore
  via `RateLimitConcern.store=`, so the whole suite runs with the limits live.
- Locally (dev cache is memory_store) restart the server to clear counters.

## Dev environment

- `docker compose up -d` runs the Rails app on http://localhost:3003. It requires the
  `promise_kms` service from the sibling repo `../promise_key_registry` (start its
  `docker compose up -d` too) — both join the external `promise-network`. If kms is
  down, requests 500 with `SocketError (getaddrinfo: Name or service not known)`.
  Both services use `restart: unless-stopped`, so they come back after a
  reboot/Docker restart — if kms is still down, someone `docker compose stop`ped it;
  restart it with `docker compose up -d` in `../promise_key_registry`.
- The dev database is SQLite at `db/development.sqlite3`, a plain file in the repo dir
  mounted into the container. **It is shared across branch checkouts** — switching
  branches does not switch databases, so a branch with different migrations (or renamed
  tables) leaves the db mismatched for other branches. Symptom:
  `Could not find table '...'` on boot/requests.
  - Fix: move/delete `db/development.sqlite3` (and its `-shm`/`-wal` files), then
    restart the container. `db:prepare` runs on container start and rebuilds from
    `db/schema.rb`. Dev data is lost, which is fine.
  - **After a rebuild, sign-in 500s** with `NoMethodError (undefined method 'public_key'
    for nil)` in `id_token.rb` — the rebuilt db has no row in `trust_certificates`
    (nothing seeds it; certs only last 2 days anyway). Fix:
    `docker compose exec web bin/rails runner "Trust::Certificate.rotate!"`
- To test the e-mail confirmation flow locally: mails don't send from dev, but the
  mailer logs the magic link — `grep magic-link log/development.log | tail -1` — and
  `PROMISE_DEV_HOST` (set in docker-compose.yml) makes the URL point at :3003.
- `rails db:prepare` only runs at container **start** (it's in the compose `command:`) —
  after db changes you must `docker compose restart web`, not just wait.
- The registration flow's verify_human step shows a Cloudflare Turnstile check (test
  mode) — automation can't complete registrations end-to-end; hand that step to a
  human, or preview flash-gated states via dev params (e.g. the confirm page's
  account-created celebration replays with `/confirm?client_id=...&celebrate=1`).

## Verifying the CSS page animations

Several pages (verify_email, create_password, confirm) play multi-second pure-CSS
"two-screen" shows. When checking them via browser automation:

- Screenshot round-trips are slower than the shows, so you always catch the end
  state. Scrub instead: `document.getAnimations().forEach(a => {a.pause();
  a.currentTime = <ms>})`, screenshot, then `.forEach(a => a.play())`.
- Backgrounded automation tabs defer rendering — animation clocks are set at load,
  so a hidden tab shows stale computed styles and then jumps straight to the final
  frame when woken. Probe computed styles/scrollLeft via JS rather than trusting
  what "plays".
- The two-screen containers must use `overflow: clip`, never `hidden`: a hidden box
  is still programmatically scrollable, and autofocusing the still-offscreen screen
  makes the browser scroll the whole show out of view (symptom: blank card for the
  animation's duration, then the content pops in).
