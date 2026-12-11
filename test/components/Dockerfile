ARG BASE_IMAGE=ghcr.io/datadog/images-rb/engines/ruby:4.0-centos-gcc
FROM ${BASE_IMAGE}
ARG RUBYGEMS_VERSION
ARG BUNDLER_VERSION
RUN if [ -n "$RUBYGEMS_VERSION" ]; then gem update --system "$RUBYGEMS_VERSION" --no-document; fi
RUN gem install bundler --version "$BUNDLER_VERSION" --no-document --install-dir "$(ruby -e 'puts Gem.default_dir')"
ENV BUNDLER_VERSION=${BUNDLER_VERSION} BUNDLE_VERSION=${BUNDLER_VERSION} EXPECTED_RUBYGEMS_VERSION=${RUBYGEMS_VERSION}
COPY versions.rb /component_versions.rb
