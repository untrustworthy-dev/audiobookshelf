ARG BASE_IMAGE=cgr.dev/chainguard/wolfi-base:latest
# Compiled into the web client; the server also answers on / by prefixing unprefixed requests.
ARG ROUTER_BASE_PATH=/audiobookshelf

#=============#
# Build Stage #
#=============#
FROM ${BASE_IMAGE} AS build_nunicode
LABEL stage=build

# nunicode isn't on GitHub, so duck can't track it: pinned here instead.
ARG NUNICODE_URL=https://bitbucket.org/alekseyt/nunicode/get/dea05c47ee53a27c352b8a5d0055b197e8f6f506.tar.gz
ARG NUNICODE_SHA256=d24da1ff6f96b72b48a1603d1645b4138472934facf6e35c01dddcd62f442674

WORKDIR /build

RUN --mount=type=cache,target=/var/cache,sharing=locked apk upgrade && apk add bash ca-certificates cmake curl gcc make sqlite-dev

SHELL ["/bin/bash", "-c"]

RUN <<ENDRUN
set -uex
umask 0022
curl -fqsSL -o nunicode.tar.gz "${NUNICODE_URL}"
echo "${NUNICODE_SHA256}  nunicode.tar.gz" | sha256sum -c -
mkdir nunicode
tar -xzf nunicode.tar.gz -C nunicode --strip-components=1
cmake -S nunicode -B nunicode/build -DCMAKE_BUILD_TYPE=Release -DNU_BUILD_SQLITE3_EXT=ON
make -C nunicode/build -j$(getconf _NPROCESSORS_ONLN) nusqlite3
strip --strip-unneeded nunicode/build/sqlite3/libnusqlite3.so
ENDRUN

FROM ${BASE_IMAGE} AS build_audiobookshelf
LABEL stage=build
ARG ROUTER_BASE_PATH

WORKDIR /build

RUN --mount=type=cache,target=/var/cache,sharing=locked apk upgrade && apk add bash ca-certificates curl gcc jq libuv-dev make nodejs-24 npm python-3.14 sqlite-dev

SHELL ["/bin/bash", "-c"]

RUN --mount=type=bind,source=.github/dependency-versions.json,target=/build/dv.json \
    --mount=type=bind,source=scripts/fetch-dep.sh,target=/usr/local/bin/fetch-dep <<ENDRUN
set -uex
umask 0022
fetch-dep audiobookshelf
ENDRUN

# sqlite3's bundled node-gyp needs distutils, which Python 3.12 removed, so its install
# script is skipped and the addon is built with Wolfi's node-gyp against Wolfi's SQLite.
RUN <<ENDRUN
set -uex
umask 0022
cd audiobookshelf
(cd client && npm ci && npm run generate)
npm ci --include=dev --ignore-scripts
npm run build:server
rm -rf node_modules
npm ci --omit=dev --ignore-scripts
cd node_modules/sqlite3
node-gyp rebuild --nodedir=/usr --sqlite=/usr
mv build/Release/node_sqlite3.node .
rm -rf build deps
mkdir -p build/Release
mv node_sqlite3.node build/Release/
ENDRUN

#===============#
# Runtime Stage #
#===============#
FROM ${BASE_IMAGE} AS audiobookshelf
ARG SOURCE_DATE_EPOCH=0
ARG ROUTER_BASE_PATH

RUN --mount=type=cache,target=/var/cache,sharing=locked \
    --mount=type=bind,from=build_audiobookshelf,source=/build/audiobookshelf,target=/mnt/audiobookshelf \
    --mount=type=bind,from=build_nunicode,source=/build/nunicode/build/sqlite3/libnusqlite3.so,target=/mnt/libnusqlite3.so \
    --mount=type=bind,source=files,target=/mnt/files <<ENDRUN
set -uex
umask 0022
apk add --no-interactive curl ffmpeg-9.1 libcurl-minimal libstdc++ nodejs-24 sqlite-libs tzdata
mkdir -p /opt/audiobookshelf/client /usr/local/lib/nusqlite3
cp -a /mnt/audiobookshelf/package.json /mnt/audiobookshelf/dist-server /mnt/audiobookshelf/node_modules /opt/audiobookshelf/
cp -a /mnt/audiobookshelf/client/dist /opt/audiobookshelf/client/
cp /mnt/libnusqlite3.so /usr/local/lib/nusqlite3/libnusqlite3.so
cp -a /mnt/files/. /
find /entry.d -type f -regex '.*\.\(sh\|envsh\)$' -print0 | xargs -r0 chmod +x
chmod +x /entry.sh
mkdir -p /config /media /metadata
chmod 700 /config /media /metadata
chown nonroot:nonroot /config /media /metadata
find / -xdev -exec touch -hd "@${SOURCE_DATE_EPOCH}" {} + || true
ENDRUN

ENV APP_BIN=node \
    CONFIG_PATH=/config \
    FFMPEG_PATH=/usr/bin/ffmpeg \
    FFPROBE_PATH=/usr/bin/ffprobe \
    METADATA_PATH=/metadata \
    NODE_ENV=production \
    NUSQLITE3_PATH=/usr/local/lib/nusqlite3/libnusqlite3.so \
    ROUTER_BASE_PATH=${ROUTER_BASE_PATH} \
    SKIP_BINARIES_CHECK=1 \
    SOURCE=docker
EXPOSE 3333
HEALTHCHECK --interval=30s --timeout=5s --start-period=90s --retries=5 \
  CMD [ "curl", "-fsSg", "-o", "/dev/null", "--max-time", "2", "-K", "/tmp/healthcheck.curl" ]
STOPSIGNAL SIGINT
VOLUME [ "/config", "/media", "/metadata" ]
USER nonroot
ENTRYPOINT [ "/entry.sh" ]
CMD [ "node", "/opt/audiobookshelf/dist-server/index.js" ]
