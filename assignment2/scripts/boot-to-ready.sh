#!/usr/bin/env bash
# boot-to-ready.sh <label> <host> <start-epoch-seconds>
#
# Polls http://<host>/ until it answers 200, then prints how long it has been
# since <start-epoch-seconds>. The caller takes START immediately before the
# command that asks AWS for the instance, so the number covers launch, boot,
# (for converge-on-boot) SSM registration and the Ansible run, and service start.
set -euo pipefail

label=${1:?usage: boot-to-ready.sh <label> <host> <start-epoch>}
host=${2:?usage: boot-to-ready.sh <label> <host> <start-epoch>}
start=${3:?usage: boot-to-ready.sh <label> <host> <start-epoch>}

until curl -fsS -m 2 "http://${host}/" >/dev/null 2>&1; do
  sleep 2
done

echo "${label}: $(( $(date +%s) - start )) seconds"
