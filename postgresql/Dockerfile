# The PostgreSQL image for Zulip's database, published as
# ghcr.io/zulip/zulip-postgresql.  It is the official PostgreSQL
# image, plus the dictionary files which Zulip's full-text search
# configuration reads, and the PGroonga extension.
#
# The version of zulip/zulip to take files from is required; to build
# locally:
#   docker build --build-arg ZULIP_GIT_REF=main postgresql/

ARG POSTGRESQL_VERSION=18
FROM postgres:$POSTGRESQL_VERSION

ARG ZULIP_GIT_REF

# PGroonga comes from the PGroonga project's own packages, as it does
# for Zulip installed outside of Docker.
#
# PostgreSQL reads the dictionary files whenever it loads Zulip's
# full-text search dictionary, not only when the database is created;
# they must stay in place, as en_us.dict, en_us.affix and
# zulip_english.stop, for as long as the database exists.  Debian's
# PostgreSQL packaging provides the first two from whichever hunspell
# dictionaries are installed.
# hadolint ignore=DL3008
RUN . /etc/os-release \
    && apt-get update \
    && apt-get install -y --no-install-recommends ca-certificates wget \
    && wget -nv -O /tmp/groonga-apt-source.deb \
        "https://packages.groonga.org/debian/groonga-apt-source-latest-$VERSION_CODENAME.deb" \
    && apt-get install -y --no-install-recommends /tmp/groonga-apt-source.deb \
    && rm /tmp/groonga-apt-source.deb \
    && apt-get update \
    && apt-get install -y --no-install-recommends \
        hunspell-en-us \
        "postgresql-$PG_MAJOR-pgdg-pgroonga" \
    && apt-get purge -y --auto-remove wget \
    && rm -rf /var/lib/apt/lists/* \
    && test -e "/usr/share/postgresql/$PG_MAJOR/tsearch_data/en_us.dict" \
    && test -e "/usr/share/postgresql/$PG_MAJOR/tsearch_data/en_us.affix"
ADD --chmod=644 \
    https://raw.githubusercontent.com/zulip/zulip/$ZULIP_GIT_REF/puppet/zulip/files/postgresql/zulip_english.stop \
    /usr/share/postgresql/$PG_MAJOR/tsearch_data/zulip_english.stop

# These run, in this order, when the image initializes an empty data
# directory.
ADD --chmod=644 \
    https://raw.githubusercontent.com/zulip/zulip/$ZULIP_GIT_REF/scripts/setup/create-db.sql \
    /docker-entrypoint-initdb.d/zulip-create-db.sql
COPY --chmod=644 create-pgroonga.sql /docker-entrypoint-initdb.d/zulip-create-pgroonga.sql
