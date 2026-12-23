#!/usr/bin/env bash

DEVELOPMENT_PROJECT_FOLDER="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd -P)"
# Keep notebooks, SQLite, and attachments separate from the personal installation.
DEVELOPMENT_DATA_FOLDER="$DEVELOPMENT_PROJECT_FOLDER/tmp/dev-data"
# After dependency changes, rebuild explicitly and select the resulting image:
# docker build --target development -t arquivo-development:local .
# ARQUIVO_DEV_IMAGE=arquivo-development:local ./bin/start-server
DEVELOPMENT_IMAGE="${ARQUIVO_DEV_IMAGE:-ghcr.io/filipamv/arquivo-development:latest}"
DEVELOPMENT_SERVER_NAME=arquivo-development
DEVELOPMENT_SERVER_PORT=3000

prepare_development_container() {
  if ! command -v git > /dev/null; then
    echo "Git is missing. Install Git before starting a development container." >&2
    exit 1
  fi

  if ! GIT_NAME="$(git -C "$DEVELOPMENT_PROJECT_FOLDER" config --get user.name)" ||
     ! GIT_EMAIL="$(git -C "$DEVELOPMENT_PROJECT_FOLDER" config --get user.email)" ||
     [ -z "$GIT_NAME" ] || [ -z "$GIT_EMAIL" ]; then
    echo "Configure a Git author name and email for this checkout before starting:" >&2
    echo "  git -C \"$DEVELOPMENT_PROJECT_FOLDER\" config user.name \"Your Name\"" >&2
    echo "  git -C \"$DEVELOPMENT_PROJECT_FOLDER\" config user.email \"you@example.com\"" >&2
    exit 1
  fi

  DEVELOPMENT_USER="${USER:-}"
  if [ -z "$DEVELOPMENT_USER" ]; then
    echo "USER must be set before starting a development container." >&2
    exit 1
  fi

  if ! command -v docker > /dev/null; then
    echo "Docker CLI is missing. Install Docker before starting a development container." >&2
    exit 1
  fi

  if ! docker info --format 'Docker engine: {{.ServerVersion}}'; then
    echo "Docker is unavailable. If using Colima, run 'colima start' first." >&2
    exit 1
  fi

  if ! docker image inspect "$DEVELOPMENT_IMAGE" --format 'Development image: {{.Id}}'; then
    echo "Development image is unavailable. Pull it explicitly with:" >&2
    echo "  docker pull $DEVELOPMENT_IMAGE" >&2
    exit 1
  fi

  mkdir -p "$DEVELOPMENT_DATA_FOLDER"
  echo "Development data: $DEVELOPMENT_DATA_FOLDER"

  # Preserve the image's Linux dependencies beneath the source mount rather than
  # using host dependencies. Docker removes these volumes when the container exits.
  DEVELOPMENT_DOCKER_ARGS=(
    --rm --init --interactive --tty --pull never
    --env RAILS_ENV=development
    --env BINDING=0.0.0.0
    --env ARQUIVO_PATH=/data
    --env DATABASE_URL=sqlite3:///data/database.sqlite3
    --env ARQUIVO_STORAGE_PATH=/data/storage
    --env "ARQUIVO_USER=$DEVELOPMENT_USER"
    --env "ARQUIVO_GIT_NAME=$GIT_NAME"
    --env "ARQUIVO_GIT_EMAIL=$GIT_EMAIL"
    --mount "type=bind,source=$DEVELOPMENT_PROJECT_FOLDER,target=/arquivo"
    --mount "type=bind,source=$DEVELOPMENT_DATA_FOLDER,target=/data"
    --volume /arquivo/vendor
    --volume /arquivo/node_modules
  )
}
