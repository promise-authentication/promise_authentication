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

## Security audit (CI)

`.github/workflows/audit.yml` runs `bundle-audit check --update` and
`yarn audit --groups dependencies devDependencies`. bundler-audit is not in the
bundle: `gem install bundler-audit` and run `bundle-audit` directly. Advisories
that can't be fixed yet go in `.bundler-audit.yml` (`ignore:`) with the reason and
the condition for removing them. simplecov's fixes need Ruby >= 3.3, so they are
ignored there until the Ruby upgrade. For a vulnerable transitive JS package
whose fix fits the existing range, delete its block from `yarn.lock` and run
`yarn install`.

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

Known noise: `verify_human` and `password-new` differ run to run even against the
same server (both show a Turnstile widget, which loads async). Shoot the same
server twice to tell noise from change. The baseline checkout can live anywhere
(e.g. a scratch dir); it gets its own `db/development.sqlite3`.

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
