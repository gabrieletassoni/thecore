# shellcheck shell=bash
# The deploy targets of a host app, for ci/bin/rc-deploy and ci/bin/production-deploy, sourced in the
# app's checkout. A target is a provider directory vendor/deploytargets/<provider>/ with a host file
# (docker_dev_host for tests, docker_host for production) and one <installation>.env; renaming the host
# file (docker_host.disabled) turns it off.

# find_installations <host file> <what to do after the fix>: the array `installations` gets the .env of
# every active target. 1, with the remedy, when a target does not have exactly one: docker-deploy.sh
# deletes the provider's files on the host after the first. Leaves `nullglob` on.
find_installations() {
  local host_file="$1" then_do="$2" file provider found
  installations=()
  shopt -s nullglob
  for file in vendor/deploytargets/*/"$host_file"; do
    provider="$(dirname "$file")"
    found=("$provider"/*.env)
    if [ "${#found[@]}" -ne 1 ]; then
      echo "$provider has ${#found[@]} <installation>.env files: a target has one."
      echo "Give each installation its own directory in vendor/deploytargets, or turn the target off by renaming $host_file"
      echo "to $host_file.disabled. $then_do"
      return 1
    fi
    installations+=("${found[@]}")
  done
}
