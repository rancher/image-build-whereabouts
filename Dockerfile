ARG BCI_IMAGE=registry.suse.com/bci/bci-busybox
ARG GO_IMAGE=rancher/hardened-build-base:v1.26.12b2

# Image that provides cross compilation tooling.
FROM --platform=$BUILDPLATFORM tonistiigi/xx:1.10.0 AS xx

FROM --platform=$BUILDPLATFORM ${GO_IMAGE} AS base-builder
# copy xx scripts to your build stage
COPY --from=xx / /
RUN apk add file make git

FROM base-builder AS whereabouts-builder
ARG TAG
ARG PKG="github.com/k8snetworkplumbingwg/whereabouts"
RUN git clone --depth=1 https://${PKG}.git $GOPATH/src/${PKG}
WORKDIR $GOPATH/src/${PKG}
RUN git fetch --all --tags --prune
RUN git checkout tags/${TAG} -b ${TAG}
RUN go mod download
COPY go-mod-overrides ./go-mod-overrides
RUN go-mod-replacer -local ./go-mod-overrides

# cross-compilation setup
ARG TARGETPLATFORM
ENV GOFIPS140=v1.26.0
RUN GIT_COMMIT=$(git rev-parse --short HEAD) \
    export GO_LDFLAGS="-s \
    -X ${PKG}/pkg/version.Version=${TAG} \
    -X ${PKG}/pkg/version.GitCommit=${GIT_COMMIT} \
    " && xx-go --wrap && \
    go-build-static.sh -gcflags=-trimpath=${GOPATH}/src -o bin/whereabouts ./cmd/ && \
    go-build-static.sh -gcflags=-trimpath=${GOPATH}/src -o bin/ip-control-loop ./cmd/controlloop/ && \
    go-build-static.sh -gcflags=-trimpath=${GOPATH}/src -o bin/ip-reconciler ./cmd/reconciler/ && \
    go-build-static.sh -gcflags=-trimpath=${GOPATH}/src -o bin/node-slice-controller ./cmd/nodeslicecontroller/
RUN go-assert-fips.sh bin/*
RUN xx-verify --static bin/*

FROM ${BCI_IMAGE}
ARG PKG="github.com/k8snetworkplumbingwg/whereabouts"
COPY --from=whereabouts-builder /go/src/${PKG}/bin/whereabouts .
COPY --from=whereabouts-builder /go/src/${PKG}/bin/ip-control-loop .
COPY --from=whereabouts-builder /go/src/${PKG}/bin/ip-reconciler .
COPY --from=whereabouts-builder /go/src/${PKG}/bin/node-slice-controller .
COPY --from=whereabouts-builder /go/src/${PKG}/script/install-cni.sh .
COPY --from=whereabouts-builder /go/src/${PKG}/script/lib.sh .
COPY --from=whereabouts-builder /go/src/${PKG}/script/token-watcher.sh .
ARG BCI_IMAGE
LABEL org.opencontainers.image.url="https://hub.docker.com/r/rancher/hardened-whereabouts"
LABEL org.opencontainers.image.source="https://github.com/rancher/image-build-whereabouts"
LABEL org.opencontainers.image.base.name="${BCI_IMAGE}"
CMD ["/install-cni.sh"]
