#!/usr/bin/env bash
set -euo pipefail

settings="$HOME/.omp/agent/config.yml"
if [ ! -f "$settings" ] && [ -f "$HOME/.omp/agent/config.yaml" ]; then
  settings="$HOME/.omp/agent/config.yaml"
fi

# Read YAML without starting OMP; leave all other settings to its own writer.
for variant in dark light; do
  if ! yq -e ".theme.$variant == \"noctalia\"" "$settings" >/dev/null 2>&1; then
    '@omp@' config set "theme.$variant" noctalia
  fi
done
