#!/bin/sh
# Builds database_query.zip. trilogy is a native gem, so it is compiled inside the Lambda Ruby image.
# A copy compiled outside that image would not load on Lambda.
set -e
cd "$(dirname "$0")"
rm -f database_query.zip
docker run --rm -v "$PWD":/var/task -w /var/task --entrypoint sh public.ecr.aws/lambda/ruby:4.0 -c '
  set -e
  dnf install -y gcc make openssl-devel zip >/dev/null
  bundle config set --local path vendor/bundle
  bundle config set --local without test
  bundle install
  zip -qr database_query.zip database_query.rb vendor
  rm -rf .bundle vendor Gemfile.lock
  chown '"$(id -u):$(id -g)"' database_query.zip'
