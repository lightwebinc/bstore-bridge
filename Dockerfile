# syntax=docker/dockerfile:1.29.0@sha256:572cebbc2b15e6f84c077742952674889cb63cd5e9b80abdffcbe587b6f19183
#
# The bridge, a static binary on a distroless nonroot base:
#
#   docker build -t ghcr.io/lightwebinc/bstore-bridge .
#
# No ENV defaults are baked in: the incumbent, its lookup hosts, the node,
# the settlement leg and the overlay hosts are addresses of somebody's
# deployment. Pass them in the configuration file (docs/bridge.md),
# mounted read-only, for example at /etc/bstore-bridge/bridge.json.
#
# The data directory, /var/lib/bstore-bridge, is in the image, empty, owned
# by nonroot and mode 0700, so a new named volume mounted there starts with
# the same owner and mode:
#
#   docker run --rm -v bridge-data:/var/lib/bstore-bridge ghcr.io/lightwebinc/bstore-bridge init -data /var/lib/bstore-bridge
#
# The incumbent's key never belongs in this image or its volume: `claim`
# is run where that key is.

FROM --platform=$BUILDPLATFORM golang:1.27-alpine@sha256:116c17d8c68fa18fe4d06e6701246279c4640780f2b45d91282fa33b3bc8e3b1 AS builder
RUN apk add --no-cache git ca-certificates
WORKDIR /src
ENV GOWORK=off

COPY go.mod go.sum ./
RUN --mount=type=cache,target=/go/pkg/mod \
    go mod download

COPY . .
ARG VERSION=dev
# The platform BuildKit is building for. Declared without a value: a
# default here would replace BuildKit's value, and every platform's image
# would carry binaries for the default architecture.
ARG TARGETOS
ARG TARGETARCH
ARG TARGETPLATFORM
RUN --mount=type=cache,target=/go/pkg/mod \
    --mount=type=cache,target=/root/.cache/go-build \
    set -eux; mkdir -p /out /state/bstore-bridge; \
    CGO_ENABLED=0 GOOS=${TARGETOS} GOARCH=${TARGETARCH} \
      go build -trimpath -buildvcs=false \
        -ldflags "-s -w -X main.version=${VERSION}" \
        -o /out/bstore-bridge ./cmd/bstore-bridge

# Refuse an image whose binaries are not for its platform: each one's ELF
# machine (bytes 18-19) must match TARGETPLATFORM, read apart from the
# TARGETARCH the build used.
RUN set -eu; \
    case "${TARGETPLATFORM}" in linux/amd64*) want='3e 00';; linux/arm64*) want='b7 00';; \
      *) echo "unsupported TARGETPLATFORM '${TARGETPLATFORM}'" >&2; exit 1;; esac; \
    for b in /out/*; do \
      got=$(od -An -tx1 -j18 -N2 "$b" | xargs); \
      [ "$got" = "$want" ] || { echo "$b: ELF machine '$got', want '$want' for ${TARGETPLATFORM}" >&2; exit 1; }; \
    done

FROM gcr.io/distroless/static:nonroot@sha256:8ce6dd87e9823c5b48dcfb2c8604714ccb351ce59607327bcc4957448da279b5
USER nonroot:nonroot
COPY --from=builder /out/bstore-bridge /usr/local/bin/bstore-bridge
COPY --from=builder --chown=65532:65532 --chmod=0700 /state/bstore-bridge /var/lib/bstore-bridge
# The licences travel with the image: the binary statically contains bstore,
# go-sdk and the other modules LICENSE-THIRD-PARTY lists.
COPY LICENSE NOTICE LICENSE-THIRD-PARTY /usr/share/doc/bstore-bridge/
EXPOSE 8096
ENTRYPOINT ["/usr/local/bin/bstore-bridge"]
