#!/usr/bin/env bash
# ALZAIX AI Gateway installer (https://alzaix.ai). Installs or upgrades the gateway on this machine's Docker.
#
#   bash install.sh                          install, or upgrade keeping passwords and data
#   ALZAIX_LICENSE=... bash install.sh       skip the license prompt
#   ALZAIX_ORG="Acme" bash install.sh        skip the organization prompt
#   ALZAIX_DIR=/opt/alzaix bash install.sh   another folder (default: ~/alzaix, or this folder if it holds an installation)
#   ALZAIX_PORT=9090 bash install.sh         another local port (default: 8080; on an upgrade, changes the port)
# Run from a terminal, it asks for the folder and the port; with ALZAIX_* variables it asks nothing.
# Custom settings (SSO, extra variables) go in compose.override.yaml next to compose.yaml: upgrades rewrite
# compose.yaml but never touch the override file.
#
# What it does: creates the folder, generates random passwords in a private .env (mode 600), writes
# compose.yaml, pulls the public images and starts PostgreSQL and the gateway, published on 127.0.0.1 only.
# Nothing is sent to ALZAIX: the gateway's only outbound call is the daily renewal of a paid license
# (monthly usage totals only). Read it before running; this file is everything that runs.
set -euo pipefail

VERSION="${ALZAIX_VERSION:-__VERSION__}"
REGISTRY="${ALZAIX_REGISTRY:-ghcr.io/alzaix-ai-gateway}"
REPO_URL=https://github.com/alzaix-ai-gateway/installer

say() { printf '\033[1;36m▸\033[0m %s\n' "$*"; }
fail() { printf '\033[1;31m✖\033[0m %s\n' "$*" >&2; exit 1; }

command -v docker >/dev/null || fail "Docker not found. Install Docker 24 or later and run this again."
docker compose version >/dev/null 2>&1 || fail "Docker Compose v2 is missing (the 'docker compose' command)."
docker info >/dev/null 2>&1 || fail "Docker is not running, or your user cannot access it."
[ -r /dev/urandom ] || fail "/dev/urandom is not readable."
command -v base64 >/dev/null || fail "base64 is missing."
command -v curl >/dev/null || fail "curl is missing."
case "$VERSION" in __*__) VERSION=latest ;; esac  # unpublished copy: no version stamped

# Random values come from /dev/urandom (no openssl needed: some Macs have an openssl built for another CPU).
secret() { head -c "$(( $1 * 8 ))" /dev/urandom | LC_ALL=C tr -dc 'A-Za-z0-9' | cut -c1-"$2"; }
hex() { head -c "$1" /dev/urandom | od -An -tx1 | tr -d ' \n'; }
uuid() {
  if [ -r /proc/sys/kernel/random/uuid ]; then cat /proc/sys/kernel/random/uuid
  elif command -v uuidgen >/dev/null; then uuidgen | tr 'A-Z' 'a-z'
  else hex 16 | sed -E 's/^(.{8})(.{4}).(.{3}).(.{3})(.{12})$/\1-\2-4\3-a\4-\5/'
  fi
}

# A port is taken when something already answers on it.
port_busy() { (exec 3<>"/dev/tcp/127.0.0.1/$1") 2>/dev/null; }
valid_port() { [[ "$1" =~ ^[0-9]+$ ]] && [ "$1" -ge 1024 ] && [ "$1" -le 65535 ]; }
next_free_port() { local p=$1; while port_busy "$p" && [ "$p" -lt 65535 ]; do p=$((p + 1)); done; echo "$p"; }
ask() { local answer; read -r -p "$1 [$2]: " answer; echo "${answer:-$2}"; }

# Folder: ALZAIX_DIR; else this folder if it already holds an installation; else ~/alzaix (asked when interactive).
if [ -n "${ALZAIX_DIR:-}" ]; then DIR="$ALZAIX_DIR"
elif [ -f ./.env ] && grep -q '^ALZAIX_VERSION=' ./.env; then DIR="$PWD"
elif [ -t 0 ]; then
  echo "The gateway, its database settings and its passwords will live in one folder (it does not need to be the one you are in)."
  DIR="$(ask "Install folder" "$HOME/alzaix")"
else DIR="$HOME/alzaix"
fi
case "$DIR" in "~"*) DIR="$HOME${DIR#\~}" ;; esac
mkdir -p "$DIR"
chmod 700 "$DIR"
cd "$DIR"
DIR="$PWD"

if [ -f .env ]; then
  say "Existing installation found in $DIR: upgrading to version $VERSION (passwords and data are kept)."
  sed -i.bak "s/^ALZAIX_VERSION=.*/ALZAIX_VERSION=$VERSION/" .env && rm -f .env.bak
  if [ -n "${ALZAIX_PORT:-}" ]; then
    valid_port "$ALZAIX_PORT" || fail "Invalid port: $ALZAIX_PORT (use a number from 1024 to 65535)."
    sed -i.bak "s/^ALZAIX_PORT=.*/ALZAIX_PORT=$ALZAIX_PORT/" .env && rm -f .env.bak
    say "Port changed to $ALZAIX_PORT."
  fi
  if [ -n "${ALZAIX_LICENSE:-}" ]; then
    grep -v '^ALZAIX_LICENSE=' .env > .env.tmp && printf 'ALZAIX_LICENSE=%s\n' "$ALZAIX_LICENSE" >> .env.tmp && mv .env.tmp .env
  fi
else
  say "Installing ALZAIX AI Gateway $VERSION in $DIR"
  ORG="${ALZAIX_ORG:-}"
  if [ -z "$ORG" ] && [ -t 0 ]; then read -r -p "Your organization name: " ORG; fi
  ORG="$(printf '%s' "$ORG" | tr -d '\n\r#"'"'"'$`\\' | cut -c1-120)"
  [ -n "$ORG" ] || ORG="My organization"
  LICENSE="${ALZAIX_LICENSE:-}"
  # Asked only from a terminal and when ALZAIX_LICENSE is not set at all (ALZAIX_LICENSE="" = install without one).
  if [ -z "${ALZAIX_LICENSE+set}" ] && [ -t 0 ]; then
    echo "Paste the license you received by e-mail (it starts with alzaix1.). No license yet? Start a free trial at https://alzaix.ai/#trial"
    read -r -p "License: " LICENSE
  fi
  LICENSE="$(printf '%s' "$LICENSE" | tr -d ' \n\r')"
  case "$LICENSE" in
    alzaix1.*.*) ;;
    "") say "No license for now: paste it later in the console under Settings → License." ;;
    *) fail "That does not look like an ALZAIX license (it starts with alzaix1.)." ;;
  esac
  PORT="${ALZAIX_PORT:-}"
  if [ -z "$PORT" ]; then
    PORT="$(next_free_port 8080)"
    [ "$PORT" = 8080 ] || echo "Port 8080 is already in use on this machine; suggesting $PORT."
    if [ -t 0 ]; then
      echo "Local port for the console and the API (published on 127.0.0.1 only; you can change it later)."
      PORT="$(ask "Port" "$PORT")"
    fi
  fi
  valid_port "$PORT" || fail "Invalid port: $PORT (use a number from 1024 to 65535)."
  port_busy "$PORT" && fail "Port $PORT is already in use. Run again and choose another, e.g. ALZAIX_PORT=$(next_free_port "$PORT") bash install.sh"
  umask 077
  ADMIN_PASSWORD="$(secret 48 44)"
  cat > .env <<EOF
# Generated by the ALZAIX installer on $(date -u +%Y-%m-%dT%H:%MZ). Keep a copy in your password vault.
# Losing ALZAIX_ENCRYPTION_KEY makes the stored provider keys and conversations unreadable.
ALZAIX_VERSION=$VERSION
ALZAIX_REGISTRY=$REGISTRY
ALZAIX_PORT=$PORT
ALZAIX_ORG=$ORG
ALZAIX_TENANT_ID=$(uuid)
ALZAIX_ADMIN_PASSWORD=$ADMIN_PASSWORD
ALZAIX_DB_PASSWORD=$(secret 48 40)
ALZAIX_CATALOG_PASSWORD=$(secret 48 40)
ALZAIX_RUNTIME_PASSWORD=$(secret 48 40)
ALZAIX_ENCRYPTION_KEY=$(head -c 32 /dev/urandom | base64 | tr -d '\n')
ALZAIX_LICENSE=$LICENSE
EOF
  chmod 600 .env
  NEW=1
fi

cat > compose.yaml <<'EOF'
# ALZAIX AI Gateway: PostgreSQL + database migrations + gateway. Values and passwords live in .env next to this file.
name: alzaix
services:
  db:
    image: postgres:18-alpine@sha256:0115267ab5a509022df9319c77be365cef335adb71556c75f60f5360ee247e71
    environment:
      POSTGRES_PASSWORD: ${ALZAIX_DB_PASSWORD:?}
    volumes: [data:/var/lib/postgresql]
    healthcheck: {test: [CMD-SHELL, pg_isready -U postgres], interval: 3s, timeout: 3s, retries: 40}
    restart: unless-stopped
  migrate:
    image: ${ALZAIX_REGISTRY}/migrate:${ALZAIX_VERSION}
    environment:
      PGPASSWORD: ${ALZAIX_DB_PASSWORD:?}
      ALZAIX_CATALOG_PASSWORD: ${ALZAIX_CATALOG_PASSWORD:?}
      ALZAIX_FLOW_PASSWORD: ${ALZAIX_RUNTIME_PASSWORD:?}
      ALZAIX_TENANT_ID: ${ALZAIX_TENANT_ID:?}
      ALZAIX_TENANT_NAME: ${ALZAIX_ORG:?}
    depends_on: {db: {condition: service_healthy}}
    restart: "no"
  gateway:
    image: ${ALZAIX_REGISTRY}/gateway:${ALZAIX_VERSION}
    environment:
      SPRING_PROFILES_ACTIVE: admin-password
      ALZAIX_BIND_ADDRESS: 0.0.0.0
      ALZAIX_ROLES: all
      ALZAIX_SITE_ENABLED: 'false'
      ALZAIX_TENANT_ID: ${ALZAIX_TENANT_ID}
      ALZAIX_ADMIN_PASSWORD: ${ALZAIX_ADMIN_PASSWORD:?}
      ALZAIX_CATALOG_ENABLED: 'true'
      ALZAIX_FLOW_ENABLED: 'true'
      ALZAIX_CATALOG_JDBC_URL: jdbc:postgresql://db:5432/postgres?connectTimeout=5&socketTimeout=30
      ALZAIX_CATALOG_PASSWORD: ${ALZAIX_CATALOG_PASSWORD}
      ALZAIX_FLOW_PASSWORD: ${ALZAIX_RUNTIME_PASSWORD}
      ALZAIX_ENCRYPTION_KEY: ${ALZAIX_ENCRYPTION_KEY:?}
      ALZAIX_FINOPS_WORKER_ENABLED: 'true'
      ALZAIX_FINOPS_WORKER_TENANTS: ${ALZAIX_TENANT_ID}
      ALZAIX_RECONCILIATION_WORKER_TENANTS: ${ALZAIX_TENANT_ID}
      ALZAIX_HEALTH_WORKER_TENANTS: ${ALZAIX_TENANT_ID}
      ALZAIX_LICENSE: ${ALZAIX_LICENSE:-}
      ALZAIX_LICENSE_REQUIRED: 'true'
    ports: ["127.0.0.1:${ALZAIX_PORT:-8080}:8080"]
    depends_on: {migrate: {condition: service_completed_successfully}}
    read_only: true
    tmpfs: ['/tmp:rw,noexec,nosuid,size=64m']
    cap_drop: [ALL]
    security_opt: [no-new-privileges:true]
    restart: unless-stopped
volumes:
  data:
EOF

say "Pulling the images..."
docker compose pull --quiet
say "Starting the database, the migrations and the gateway..."
docker compose up -d --remove-orphans

PORT_NOW="$(grep '^ALZAIX_PORT=' .env | cut -d= -f2)"
URL="http://localhost:${PORT_NOW:-8080}"
for _ in $(seq 1 90); do
  if curl -fsS -o /dev/null "$URL/actuator/health" 2>/dev/null; then break; fi
  sleep 2
done
curl -fsS -o /dev/null "$URL/actuator/health" 2>/dev/null || fail "The gateway did not respond within 3 minutes. See: cd $DIR && docker compose logs gateway"

echo
say "Done! Console: $URL/console/   user: admin"
if [ "${NEW:-0}" = 1 ]; then
  echo "  Admin password (shown only now; also in $DIR/.env):"
  echo "  $ADMIN_PASSWORD"
  echo "  Store it in your password vault, together with a copy of the .env file."
fi
echo "  Installed in: $DIR   ·   port ${PORT_NOW:-8080} on 127.0.0.1 only (other machines cannot reach it yet)."
echo "  Access from other machines, SSO, another port, backups and security: $REPO_URL#readme"
echo "  Upgrade later: cd $DIR && curl -fsSLO $REPO_URL/releases/latest/download/install.sh && bash install.sh"
echo "  Stop: cd $DIR && docker compose down"
