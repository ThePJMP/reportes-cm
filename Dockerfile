# CM AIde release image (also used for the public demo: DEMO_MODE=true at runtime).
# Builder and runtime share Debian bookworm so the compiled release matches glibc.
ARG ELIXIR_IMAGE=hexpm/elixir:1.18.4-erlang-26.0.2-debian-bookworm-20260824-slim
ARG RUNTIME_IMAGE=debian:bookworm-slim

FROM ${ELIXIR_IMAGE} AS build

# git: heroicons and daisyui are git dependencies; curl/ca-certificates: esbuild and tailwind binaries.
RUN apt-get update -y \
 && apt-get install -y --no-install-recommends build-essential git curl ca-certificates \
 && rm -rf /var/lib/apt/lists/*

WORKDIR /app
ENV MIX_ENV=prod
RUN mix local.hex --force && mix local.rebar --force

COPY mix.exs mix.lock ./
RUN mix deps.get --only prod
COPY config config
RUN mix deps.compile

COPY priv priv
COPY lib lib
COPY assets assets
RUN mix compile
RUN mix assets.setup && mix assets.deploy

COPY rel rel
RUN mix release

FROM ${RUNTIME_IMAGE} AS runtime

RUN apt-get update -y \
 && apt-get install -y --no-install-recommends libstdc++6 openssl libncurses6 locales ca-certificates \
 && rm -rf /var/lib/apt/lists/* \
 && sed -i '/en_US.UTF-8/s/^# //g' /etc/locale.gen && locale-gen

ENV LANG=en_US.UTF-8 LANGUAGE=en_US:en LC_ALL=en_US.UTF-8 MIX_ENV=prod
WORKDIR /app
RUN chown nobody /app

COPY --from=build --chown=nobody:root /app/_build/prod/rel/reportes_cm ./
USER nobody

# The endpoint listens on 4000 (Bandit default); put a TLS-terminating proxy in front.
EXPOSE 4000
CMD ["/app/bin/server"]
