# Build stage
FROM golang:1.27.4-alpine@sha256:70bd7ddea8b6cbe5d6943cde279d6b67feb10cc924fb9100d1d8757c1575b280 AS build
RUN apk add --no-cache ca-certificates openssl
COPY scripts/distrust-compromised-cas.sh /usr/local/bin/distrust-compromised-cas
RUN sh /usr/local/bin/distrust-compromised-cas && update-ca-certificates --fresh
WORKDIR /src

# An explicit ref may be passed by scripts/upgrade.sh. For ordinary `docker compose up
# --build`, resolve HEAD from the small .git metadata included in the build
# context so the API never falls back to a misleading "dev" version.
ARG GIT_COMMIT=

# Cache dependencies.
COPY backend/go.mod backend/go.sum ./
RUN go mod download

# Build a static binary (migrations are embedded via go:embed).
COPY backend/ ./
COPY .git/ /git/
RUN resolved_ref="${GIT_COMMIT}"; \
    if [ -z "${resolved_ref}" ] || [ "${resolved_ref}" = "dev" ]; then \
      head_value="$(cat /git/HEAD)"; \
      case "${head_value}" in \
        "ref: "*) ref_path="${head_value#ref: }"; \
          resolved_ref="$(cat "/git/${ref_path}" 2>/dev/null || awk -v ref="${ref_path}" '$2 == ref { print $1 }' /git/packed-refs 2>/dev/null)" ;; \
        *) resolved_ref="${head_value}" ;; \
      esac; \
    fi; \
    case "${resolved_ref}" in \
      *[!0-9a-f]*) short_ref="${resolved_ref}" ;; \
      *) short_ref="$(printf '%s' "${resolved_ref}" | cut -c1-7)" ;; \
    esac; \
    test -n "${short_ref}"; \
    CGO_ENABLED=0 GOOS=linux go build -trimpath \
      -ldflags="-s -w -X github.com/TheTractorHacker/openfamily/backend/internal/config.buildVersion=${short_ref}" \
      -o /out/server ./cmd/server

# Backup service binary (compose profile "backup"; see docs/backup-restore.md).
# Built from the same source tree but only into the `backup` target below, so
# the API image is unchanged.
FROM build AS backup-build
RUN CGO_ENABLED=0 GOOS=linux go build -trimpath -ldflags="-s -w" -o /out/backup ./cmd/backup

# Backup stage: pg_dump (matching the pinned Postgres 16) + the backup binary.
# Build with: docker build -f backend/Dockerfile --target backup .
FROM alpine:3.22@sha256:bfe7ceb9f09ec0566c48fb93356e45a47a00be5a1dd14fa5b909e7709c66b034 AS backup
# apk upgrade: pick up security fixes released after the pinned base digest was taken.
RUN apk upgrade --no-cache && apk add --no-cache ca-certificates openssl tzdata postgresql16-client
COPY scripts/distrust-compromised-cas.sh /usr/local/bin/distrust-compromised-cas
RUN sh /usr/local/bin/distrust-compromised-cas && update-ca-certificates --fresh
COPY --from=backup-build /out/backup /usr/local/bin/backup
RUN adduser -D -H -u 10001 openfamily
USER 10001
ENTRYPOINT ["backup"]
CMD ["daemon"]

# Runtime stage
FROM alpine:3.22@sha256:bfe7ceb9f09ec0566c48fb93356e45a47a00be5a1dd14fa5b909e7709c66b034
RUN apk upgrade --no-cache && apk add --no-cache ca-certificates openssl tzdata
COPY scripts/distrust-compromised-cas.sh /usr/local/bin/distrust-compromised-cas
RUN sh /usr/local/bin/distrust-compromised-cas && update-ca-certificates --fresh
COPY --from=build /out/server /usr/local/bin/server
# Run as an unprivileged user; /data/apk is the (volume-backed) APK cache.
RUN adduser -D -H -u 10001 openfamily \
 && mkdir -p /data/apk /data/server-device && chmod 700 /data/server-device && chown -R openfamily /data
USER 10001
EXPOSE 8080
ENTRYPOINT ["server"]

