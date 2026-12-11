# Running the OLS source tests

These tests use the isolated MySQL and Redis services in [`docker-compose.test-db.yml`](../docker-compose.test-db.yml). They do not require the SEEK, Solr, or development database containers.

## One-time setup

Create local test credentials if `.env.test.local` does not already exist. This file is gitignored:

```sh
if [ ! -f .env.test.local ]; then
  umask 077
  printf 'MYSQL_ROOT_PASSWORD=%s\nMYSQL_DATABASE=seek_test\nMYSQL_USER=seek_test\nMYSQL_PASSWORD=%s\n' \
    "$(openssl rand -hex 24)" "$(openssl rand -hex 24)" > .env.test.local
fi
```

The test section of [`config/database.yml`](../config/database.yml) should use database `seek_test`, host `127.0.0.1`, port `3307`, and `MYSQL_USER` / `MYSQL_PASSWORD` from `.env.test.local`. The local config file is gitignored.

## Run

From the repository root:

```sh
docker compose -f docker-compose.test-db.yml up -d --wait
RAILS_ENV=test bin/bundle exec rails db:prepare
RAILS_ENV=test bin/bundle exec rails test \
  test/unit/ols_client_test.rb \
  test/unit/sample_controlled_vocab_test.rb \
  test/functional/sample_controlled_vocabs_controller_test.rb \
  test/functional/admin_controller_test.rb \
  test/integration/api/sample_controlled_vocab_api_test.rb
```

Stop the containers afterward; the isolated MySQL volume is kept for reruns:

```sh
docker compose -f docker-compose.test-db.yml down
```

To also delete the test database volume, use `down -v`.
