# syntax=docker/dockerfile:1
#
# ReSkate dedicated server.
#
# Build context must contain a ./Server directory with the files from the game's
# dedicated-server download (not committed to git, they are proprietary):
#   Server/ReSkateServer  Server/libsteam_api.so  Server/libtier0_s.so
#   Server/libvstdlib_s.so  Server/steamclient.so
#
#   docker build --build-arg VERSION=1.1.0 -t dudedankdave/reskate-server:1.1.0 .

# ---- build stage: validate and stage the server files ----------------------
FROM ubuntu:26.04 AS server
COPY Server/ /out/
RUN set -e; cd /out; \
    for f in ReSkateServer libsteam_api.so libtier0_s.so libvstdlib_s.so steamclient.so; do \
      [ -f "$f" ] || { echo "missing Server/$f in build context" >&2; exit 1; }; \
    done; \
    chmod 755 ReSkateServer; chmod 644 *.so

# ---- runtime stage ---------------------------------------------------------
# Ubuntu 26.04 LTS for glibc 2.43: ReSkate 20261205 needs GLIBC_2.43, Debian trixie has 2.41.
FROM ubuntu:26.04
ARG VERSION=dev
# The build of this repository: r<n> (commits on main), so the same ReSkate version can get newer images.
ARG REVISION=dev
LABEL org.opencontainers.image.title="reskate-server" \
      org.opencontainers.image.version="$VERSION" \
      org.opencontainers.image.revision="$REVISION" \
      org.opencontainers.image.source="https://github.com/dudedankdave/docker-reskate-server"
RUN apt-get update \
 && apt-get install -y --no-install-recommends libssl3t64 ca-certificates curl unzip python3-minimal libpython3-stdlib python3-discord tini \
 && rm -rf /var/lib/apt/lists/* \
 && userdel -r ubuntu \
 && useradd -m -u 1000 reskate \
 && mkdir -p /data /mods /home/reskate/.steam/sdk64 \
 && chown reskate:reskate /data /mods /home/reskate/.steam /home/reskate/.steam/sdk64
WORKDIR /app
# --chown on COPY avoids a second 49 MB layer from a recursive chown
COPY --from=server --chown=reskate:reskate /out/ /app/
# Our scripts (app/ in the repository), next to the server files
COPY --chown=reskate:reskate app/*.py /app/
# The helper services, started with RESKATE_MODE=rollover|status|bot|backup (see entrypoint.py)
COPY --chown=reskate:reskate rollover/rollover.py rollover/status.py rollover/bridge.py bot/bot.py stack/dbbackup.py stack/split_settings.py /app/tools/
COPY --chown=reskate:reskate rollover/rollover.py rollover/status.py app/leaderboard.py app/teams.py app/settings.py app/handover.py bot/console.py bot/feeds.py bot/coach.py bot/posts.py bot/team_cmds.py bot/backend.py modules/bridgeclient.py /app/tools/lib/
COPY --chown=reskate:reskate rollover/servers.example.json /config/servers.json
RUN ln -s /data/Mods /app/Mods \
 && ln -s /data/Plugins /app/Plugins \
 && ln -s /data/world-layers.json /app/world-layers.json \
 && ln -s /data/ReSkateServer.log /app/ReSkateServer.log \
 && ln -s /app/steamclient.so /home/reskate/.steam/sdk64/steamclient.so \
 && echo 3354750 > /app/steam_appid.txt \
 && chown -h reskate:reskate /app/Mods /app/Plugins /app/world-layers.json /app/ReSkateServer.log /app/steam_appid.txt \
    /home/reskate/.steam/sdk64/steamclient.so
ENV LD_LIBRARY_PATH=/app SteamAppId=3354750 HOME=/home/reskate RESKATE_IMAGE_VERSION=$VERSION \
    RESKATE_IMAGE_REVISION=$REVISION
USER reskate
VOLUME /data
# Healthy once the log shows the server is up (see healthcheck.py). Startup needs a
# Steam sign-in, so give it time before failures count.
HEALTHCHECK --interval=30s --timeout=5s --start-period=90s --retries=3 \
  CMD ["python3", "/app/healthcheck.py"]
EXPOSE 27015/udp 27016/udp
ENTRYPOINT ["/usr/bin/tini", "--", "python3", "/app/entrypoint.py"]
