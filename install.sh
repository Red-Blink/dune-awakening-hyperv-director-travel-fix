#!/usr/bin/env bash
set -euo pipefail

AFFECTED_TAG="2048594-0-shipping"
PATCH_REVISION="4"
OFFICIAL_REPOSITORY="registry.funcom.com/funcom/self-hosting/seabass-server-bg-director"
OFFICIAL_IMAGE="${OFFICIAL_REPOSITORY}:${AFFECTED_TAG}"
PATCHED_IMAGE="${OFFICIAL_REPOSITORY}:${AFFECTED_TAG}-travel-fix-r${PATCH_REVISION}"
PREVIOUS_PATCHED_IMAGE_R1="${OFFICIAL_REPOSITORY}:${AFFECTED_TAG}-travel-fix-r1"
PREVIOUS_PATCHED_IMAGE_R2="${OFFICIAL_REPOSITORY}:${AFFECTED_TAG}-travel-fix-r2"
PREVIOUS_PATCHED_IMAGE_R3="${OFFICIAL_REPOSITORY}:${AFFECTED_TAG}-travel-fix-r3"
SDK_IMAGE="mcr.microsoft.com/dotnet/sdk:8.0-alpine"
DIRECTOR_BUNDLE="Tools/Battlegroups/Director/BattlegroupDirector/Director"
PATCHED_APP_PATH="opt/dune-director-travel-fix"
AUTH_SECRET_NAME="hyperv-director-travel-fix-auth"
SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
TARGET_USER="${SUDO_USER:-${USER:-dune}}"
TARGET_HOME="$(getent passwd "$TARGET_USER" | cut -d: -f6)"
TARGET_GROUP="$(id -gn "$TARGET_USER")"
STATE_DIR="${TARGET_HOME}/.dune/director-travel-fix"
STATE_FILE="${STATE_DIR}/state.json"
BUILD_WORK=""
BUILD_ROOTFS=""
BG_NAMESPACE=""
BG_NAME=""
INSTALL_WAS_RUNNING="false"
INSTALL_RESTARTED="false"
OFFICIAL_PASSWORD_SECRET=""
OFFICIAL_USERNAME_SECRET=""

info() { printf '%s\n' "$*"; }
fail() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

require_command() {
  command -v "$1" >/dev/null 2>&1 || fail "Required command not found: $1"
}

kubectl() {
  sudo k3s kubectl "$@"
}

ctr() {
  sudo k3s ctr "$@"
}

cleanup_build() {
  if [ -n "$BUILD_ROOTFS" ] && mountpoint -q "$BUILD_ROOTFS" 2>/dev/null; then
    sudo k3s ctr images unmount "$BUILD_ROOTFS" >/dev/null 2>&1 || true
  fi
  if [ -n "$BUILD_WORK" ]; then
    sudo rm -rf "$BUILD_WORK"
  fi
  BUILD_WORK=""
  BUILD_ROOTFS=""
}

cleanup_on_exit() {
  local rc=$?
  cleanup_build
  if [ "$rc" -ne 0 ] && [ "$INSTALL_WAS_RUNNING" = "true" ] \
    && [ "$INSTALL_RESTARTED" = "false" ] && [ -n "$BG_NAME" ]; then
    info "Restoring the battlegroup's running state after the failed installation..."
    kubectl patch battlegroup "$BG_NAME" -n "$BG_NAMESPACE" --type merge \
      -p '{"spec":{"stop":false}}' >/dev/null 2>&1 || true
  fi
}

trap cleanup_on_exit EXIT

discover_battlegroup() {
  local records count
  records="$(kubectl get battlegroups -A -o json | jq -r '.items[] | [.metadata.namespace, .metadata.name] | @tsv')"
  count="$(printf '%s\n' "$records" | awk 'NF { count++ } END { print count + 0 }')"
  [ "$count" -eq 1 ] || fail "Expected exactly one battlegroup, found $count."
  IFS=$'\t' read -r BG_NAMESPACE BG_NAME <<< "$records"
  [ -n "${BG_NAMESPACE:-}" ] && [ -n "${BG_NAME:-}" ] || fail "Could not identify the battlegroup."
}

current_image() {
  kubectl get battlegroup "$BG_NAME" -n "$BG_NAMESPACE" \
    -o jsonpath='{.spec.utilities.director.spec.image}'
}

current_phase() {
  kubectl get battlegroup "$BG_NAME" -n "$BG_NAMESPACE" \
    -o jsonpath='{.status.phase}'
}

patch_battlegroup_image() {
  local image="$1" payload
  payload="$(jq -cn --arg image "$image" \
    '{spec:{utilities:{director:{spec:{image:$image}}}}}')"
  kubectl patch battlegroup "$BG_NAME" -n "$BG_NAMESPACE" --type merge -p "$payload" >/dev/null
}

patch_battlegroup_stop() {
  local stop="$1" payload
  payload="$(jq -cn --argjson stop "$stop" '{spec:{stop:$stop}}')"
  kubectl patch battlegroup "$BG_NAME" -n "$BG_NAMESPACE" --type merge -p "$payload" >/dev/null
}

auth_secret_exists() {
  kubectl get secret "$AUTH_SECRET_NAME" -n "$BG_NAMESPACE" >/dev/null 2>&1
}

read_official_auth_secrets() {
  local work rootfs config
  work="$(mktemp -d /tmp/dune-hyperv-director-auth.XXXXXX)"
  rootfs="${work}/rootfs"
  config="${rootfs}/Tools/Battlegroups/Director/BattlegroupDirector/director_config.ini"
  mkdir -p "$rootfs"
  BUILD_WORK="$work"
  BUILD_ROOTFS="$rootfs"

  ctr images mount "$OFFICIAL_IMAGE" "$rootfs" >/dev/null
  [ -f "$config" ] || fail "The official Director authentication configuration was not found."

  OFFICIAL_PASSWORD_SECRET="$(awk -F= '
    $1 == "ServerLoginPasswordSecret" {
      sub(/\r$/, "", $2); print $2; exit
    }
  ' "$config")"
  OFFICIAL_USERNAME_SECRET="$(awk -F= '
    $1 == "UsernameServerLoginSecret" {
      sub(/\r$/, "", $2); print $2; exit
    }
  ' "$config")"
  [ -n "$OFFICIAL_PASSWORD_SECRET" ] && [ -n "$OFFICIAL_USERNAME_SECRET" ] \
    || fail "The official Director authentication configuration is incomplete."

  ctr images unmount "$rootfs" >/dev/null
  BUILD_ROOTFS=""
  sudo rm -rf "$work"
  BUILD_WORK=""
}

ensure_shared_auth_secret() {
  local password_secret username_secret
  if auth_secret_exists; then
    info "Using the existing shared travel authentication configuration."
    password_secret="$(kubectl get secret "$AUTH_SECRET_NAME" -n "$BG_NAMESPACE" \
      -o jsonpath='{.data.DUNE_SERVER_LOGIN_PASSWORD_SECRET}' | base64 -d)"
    username_secret="$(kubectl get secret "$AUTH_SECRET_NAME" -n "$BG_NAMESPACE" \
      -o jsonpath='{.data.DUNE_USERNAME_SERVER_LOGIN_SECRET}' | base64 -d)"
  else
    info "Preserving the official Director authentication configuration for seamless login..."
    read_official_auth_secrets
    password_secret="$OFFICIAL_PASSWORD_SECRET"
    username_secret="$OFFICIAL_USERNAME_SECRET"
    OFFICIAL_PASSWORD_SECRET=""
    OFFICIAL_USERNAME_SECRET=""
  fi

  [ -n "$password_secret" ] && [ -n "$username_secret" ] \
    || fail "Could not load the shared travel authentication secrets."

  kubectl create secret generic "$AUTH_SECRET_NAME" -n "$BG_NAMESPACE" \
      --from-literal="DUNE_SERVER_LOGIN_PASSWORD_SECRET=${password_secret}" \
      --from-literal="DUNE_USERNAME_SERVER_LOGIN_SECRET=${username_secret}" \
      --from-literal="DUNE_LOGIN_PASSWORD_SKEW_SECONDS=300" \
      --from-literal="SERVER_LOGIN_PASSWORD_SECRET=${password_secret}" \
      --from-literal="SERVER_LOGIN_PASSWORD_SKEW_SECONDS=300" \
      --from-literal="ServerLoginPasswordSecret=${password_secret}" \
      --from-literal="UsernameServerLoginSecret=${username_secret}" \
      --from-literal="ServerLoginPasswordSecretEnvironmentVariable=DUNE_SERVER_LOGIN_PASSWORD_SECRET" \
      --from-literal="UsernameServerLoginSecretEnvironmentVariable=DUNE_USERNAME_SERVER_LOGIN_SECRET" \
      --from-literal="LoginPasswordSkew=300" \
      --from-literal="LoginPasswordSkewEnvironmentVariable=DUNE_LOGIN_PASSWORD_SKEW_SECONDS" \
      --from-literal="Secret=${username_secret}" \
      --from-literal="UsernameSecret=${username_secret}" \
      --from-literal="ServerLoginSecret=${password_secret}" \
      --from-literal="ChecksumSecret=${password_secret}" \
      --from-literal="BackendLoginConfiguration__Secret=${username_secret}" \
      --from-literal="BackendLoginConfiguration__UsernameSecret=${username_secret}" \
      --from-literal="BackendLoginConfiguration__ServerLoginSecret=${password_secret}" \
      --from-literal="BackendLoginConfiguration__ChecksumSecret=${password_secret}" \
      --from-literal="BackendLoginConfiguration__ServerLoginPasswordSecret=${password_secret}" \
      --from-literal="BackendLoginConfiguration__UsernameServerLoginSecret=${username_secret}" \
      --from-literal="BackendLoginConfiguration__ServerLoginPasswordSecretEnvironmentVariable=DUNE_SERVER_LOGIN_PASSWORD_SECRET" \
      --from-literal="BackendLoginConfiguration__UsernameServerLoginSecretEnvironmentVariable=DUNE_USERNAME_SERVER_LOGIN_SECRET" \
      --from-literal="BackendLoginConfiguration__LoginPasswordSkew=300" \
      --from-literal="BackendLoginConfiguration__LoginPasswordSkewEnvironmentVariable=DUNE_LOGIN_PASSWORD_SKEW_SECONDS" \
      --from-literal="AuthenticationConfiguration__BackendLoginConfiguration__Secret=${username_secret}" \
      --from-literal="AuthenticationConfiguration__BackendLoginConfiguration__UsernameSecret=${username_secret}" \
      --from-literal="AuthenticationConfiguration__BackendLoginConfiguration__ServerLoginSecret=${password_secret}" \
      --from-literal="AuthenticationConfiguration__BackendLoginConfiguration__ChecksumSecret=${password_secret}" \
      --from-literal="AuthenticationConfiguration__BackendLoginConfiguration__ServerLoginPasswordSecret=${password_secret}" \
      --from-literal="AuthenticationConfiguration__BackendLoginConfiguration__UsernameServerLoginSecret=${username_secret}" \
      --from-literal="AuthenticationConfiguration__BackendLoginConfiguration__ServerLoginPasswordSecretEnvironmentVariable=DUNE_SERVER_LOGIN_PASSWORD_SECRET" \
      --from-literal="AuthenticationConfiguration__BackendLoginConfiguration__UsernameServerLoginSecretEnvironmentVariable=DUNE_USERNAME_SERVER_LOGIN_SECRET" \
      --from-literal="AuthenticationConfiguration__BackendLoginConfiguration__LoginPasswordSkew=300" \
      --from-literal="AuthenticationConfiguration__BackendLoginConfiguration__LoginPasswordSkewEnvironmentVariable=DUNE_LOGIN_PASSWORD_SKEW_SECONDS" \
      --from-literal="AuthenticationConfiguration__SchemeMap__BackendLogin__Secret=${username_secret}" \
      --from-literal="AuthenticationConfiguration__SchemeMap__BackendLogin__ServerLoginPasswordSecret=${password_secret}" \
      --from-literal="AuthenticationConfiguration__SchemeMap__BackendLogin__UsernameServerLoginSecret=${username_secret}" \
      --from-literal="AuthenticationConfiguration__SchemeMap__BackendLogin__ServerLoginPasswordSecretEnvironmentVariable=DUNE_SERVER_LOGIN_PASSWORD_SECRET" \
      --from-literal="AuthenticationConfiguration__SchemeMap__BackendLogin__UsernameServerLoginSecretEnvironmentVariable=DUNE_USERNAME_SERVER_LOGIN_SECRET" \
      --from-literal="AuthenticationConfiguration__SchemeMap__BackendLogin__LoginPasswordSkew=300" \
      --from-literal="AuthenticationConfiguration__SchemeMap__BackendLogin__LoginPasswordSkewEnvironmentVariable=DUNE_LOGIN_PASSWORD_SKEW_SECONDS" \
      --dry-run=client -o json | kubectl apply -f - >/dev/null
  unset password_secret username_secret

  kubectl label secret "$AUTH_SECRET_NAME" -n "$BG_NAMESPACE" --overwrite \
    igw.funcom.com/env-for-server=default \
    igw.funcom.com/env-for-battlegroup-director=default >/dev/null
}

active_director_count() {
  kubectl get pods -n "$BG_NAMESPACE" -o json | jq '
    [.items[] | select(any(.spec.containers[]?; .image | contains("seabass-server-bg-director")))] | length
  '
}

wait_for_director_stop() {
  local elapsed=0 timeout=180 active
  while [ "$elapsed" -lt "$timeout" ]; do
    active="$(active_director_count)"
    [ "$active" -eq 0 ] && return 0
    sleep 5
    elapsed=$((elapsed + 5))
  done
  fail "The Director did not stop within ${timeout} seconds."
}

prepare_install_state() {
  local requested_stop
  requested_stop="$(kubectl get battlegroup "$BG_NAME" -n "$BG_NAMESPACE" \
    -o jsonpath='{.spec.stop}')"
  if [ "$requested_stop" != "true" ]; then
    INSTALL_WAS_RUNNING="true"
    info "Stopping the running battlegroup before applying the Director fix..."
    patch_battlegroup_stop true
  fi
  wait_for_director_stop
}

resume_battlegroup() {
  if [ "$INSTALL_WAS_RUNNING" != "true" ]; then
    info "The battlegroup was already stopped and has been left stopped."
    return
  fi
  info "Starting the battlegroup with the patched Director..."
  battlegroup start
  INSTALL_RESTARTED="true"
  info "Battlegroup restart requested successfully."
}

write_state() {
  sudo install -d -m 0755 -o "$TARGET_USER" -g "$TARGET_GROUP" "$STATE_DIR"
  jq -n \
    --arg namespace "$BG_NAMESPACE" \
    --arg battlegroup "$BG_NAME" \
    --arg originalImage "$OFFICIAL_IMAGE" \
    --arg patchedImage "$PATCHED_IMAGE" \
    --arg installedAt "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    '{namespace:$namespace,battlegroup:$battlegroup,originalImage:$originalImage,patchedImage:$patchedImage,installedAt:$installedAt}' \
    | sudo tee "$STATE_FILE" >/dev/null
  sudo chown "$TARGET_USER:$TARGET_GROUP" "$STATE_FILE"
  sudo chmod 0644 "$STATE_FILE"
}

require_stopped() {
  local phase requested_stop active_directors
  requested_stop="$(kubectl get battlegroup "$BG_NAME" -n "$BG_NAMESPACE" \
    -o jsonpath='{.spec.stop}')"
  phase="$(current_phase)"
  [ "$requested_stop" = "true" ] || fail "Stop the battlegroup with 'battlegroup stop' before changing the Director image. Reported phase: ${phase:-Unknown}."

  active_directors="$(kubectl get pods -n "$BG_NAMESPACE" -o json | jq '
    [.items[] | select(any(.spec.containers[]?; .image | contains("seabass-server-bg-director")))] | length
  ')"
  [ "$active_directors" -eq 0 ] || fail "The Director is still shutting down. Wait a moment, then run the installer again."
}

build_patched_image() {
  local work rootfs manifest_digest config_digest layer_diff_id layer_digest
  local layer_size config_size new_config_digest manifest_size new_manifest_digest created
  work="$(mktemp -d /tmp/dune-hyperv-director-fix.XXXXXX)"
  rootfs="${work}/rootfs"
  BUILD_WORK="$work"
  BUILD_ROOTFS="$rootfs"

  info "Preparing the official Director image..."
  mkdir -p "$rootfs" "${work}/oci" "${work}/layer/${PATCHED_APP_PATH}"
  ctr images export --platform linux/amd64 "${work}/source.oci.tar" "$OFFICIAL_IMAGE"
  sudo chown "$TARGET_USER:$TARGET_GROUP" "${work}/source.oci.tar"
  tar -xf "${work}/source.oci.tar" -C "${work}/oci"

  ctr images mount "$OFFICIAL_IMAGE" "$rootfs" >/dev/null
  sudo cp "${rootfs}/${DIRECTOR_BUNDLE}" "${work}/Director"
  sudo chown "$TARGET_USER:$TARGET_GROUP" "${work}/Director"
  ctr images unmount "$rootfs" >/dev/null

  info "Building the version-specific travel fix..."
  ctr images pull "$SDK_IMAGE" >/dev/null
  ctr run --rm --net-host \
    --mount "type=bind,src=${work},dst=/work,options=rbind:rw" \
    --mount "type=bind,src=${SCRIPT_DIR},dst=/src,options=rbind:ro" \
    "$SDK_IMAGE" "dune-director-travel-fix-build-$$" /bin/sh -lc '
      set -eu
      cp -a /src /work/patcher
      dotnet tool install ilspycmd --tool-path /tmp/tools --version 9.1.0.7988 >/dev/null
      /tmp/tools/ilspycmd --disable-updatecheck --dump-package --outputdir /work/app /work/Director
      dotnet run --project /work/patcher/director-travel-fix.csproj --configuration Release -- \
        /work/app/Director.dll /work/app/Director.patched.dll
      mv /work/app/Director.patched.dll /work/app/Director.dll
      cp /src/Director.runtimeconfig.json /work/app/Director.runtimeconfig.json
    '

  cp -R "${work}/app/." "${work}/layer/${PATCHED_APP_PATH}/"
  tar -C "${work}/layer" -cf "${work}/layer.tar" .
  layer_diff_id="$(sha256sum "${work}/layer.tar" | awk '{print $1}')"
  gzip -n -c "${work}/layer.tar" > "${work}/layer.tar.gz"
  layer_digest="$(sha256sum "${work}/layer.tar.gz" | awk '{print $1}')"
  layer_size="$(wc -c < "${work}/layer.tar.gz" | tr -d ' ')"
  cp "${work}/layer.tar.gz" "${work}/oci/blobs/sha256/${layer_digest}"

  manifest_digest="$(jq -r '.manifests[0].digest | sub("sha256:"; "")' "${work}/oci/index.json")"
  config_digest="$(jq -r '.config.digest | sub("sha256:"; "")' "${work}/oci/blobs/sha256/${manifest_digest}")"
  created="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

  jq \
    --arg diffId "sha256:${layer_diff_id}" \
    --arg created "$created" \
    --arg source "$OFFICIAL_IMAGE" \
    --arg revision "$PATCH_REVISION" '
      .config.Entrypoint = ["/usr/bin/dotnet", "/opt/dune-director-travel-fix/Director.dll"]
      | .config.WorkingDir = "/opt/dune-director-travel-fix"
      | .config.Labels = ((.config.Labels // {}) + {
          "io.github.red-blink.dune-selfhost.component":"hyperv-director-travel-fix",
          "io.github.red-blink.dune-selfhost.source-image":$source,
          "io.github.red-blink.dune-selfhost.patch-revision":$revision
        })
      | .rootfs.diff_ids += [$diffId]
      | .history += [{
          "created":$created,
          "created_by":"Dune Awakening Hyper-V Director travel authentication compatibility fix",
          "comment":"Generated locally from the official Funcom image"
        }]
    ' "${work}/oci/blobs/sha256/${config_digest}" > "${work}/config.json"
  config_size="$(wc -c < "${work}/config.json" | tr -d ' ')"
  new_config_digest="$(sha256sum "${work}/config.json" | awk '{print $1}')"
  cp "${work}/config.json" "${work}/oci/blobs/sha256/${new_config_digest}"

  jq \
    --arg configDigest "sha256:${new_config_digest}" \
    --argjson configSize "$config_size" \
    --arg layerDigest "sha256:${layer_digest}" \
    --argjson layerSize "$layer_size" '
      .config.digest = $configDigest
      | .config.size = $configSize
      | .layers += [{
          "mediaType":"application/vnd.docker.image.rootfs.diff.tar.gzip",
          "digest":$layerDigest,
          "size":$layerSize
        }]
    ' "${work}/oci/blobs/sha256/${manifest_digest}" > "${work}/manifest.json"
  manifest_size="$(wc -c < "${work}/manifest.json" | tr -d ' ')"
  new_manifest_digest="$(sha256sum "${work}/manifest.json" | awk '{print $1}')"
  cp "${work}/manifest.json" "${work}/oci/blobs/sha256/${new_manifest_digest}"

  jq \
    --arg digest "sha256:${new_manifest_digest}" \
    --argjson size "$manifest_size" \
    --arg name "$PATCHED_IMAGE" \
    --arg ref "${AFFECTED_TAG}-travel-fix-r${PATCH_REVISION}" '
      .manifests[0].digest = $digest
      | .manifests[0].size = $size
      | .manifests[0].annotations["io.containerd.image.name"] = $name
      | .manifests[0].annotations["org.opencontainers.image.ref.name"] = $ref
    ' "${work}/oci/index.json" > "${work}/index.json"
  mv "${work}/index.json" "${work}/oci/index.json"

  tar -C "${work}/oci" -cf "${work}/patched.oci.tar" .
  ctr images import "${work}/patched.oci.tar" >/dev/null
  ctr images inspect "$PATCHED_IMAGE" >/dev/null
  cleanup_build
}

install_fix() {
  local image
  discover_battlegroup
  image="$(current_image)"

  if [ "$image" = "$PATCHED_IMAGE" ]; then
    info "The Director travel fix is already installed."
    prepare_install_state
    ensure_shared_auth_secret
    write_state
    resume_battlegroup
    return
  fi
  if [ "$image" = "$PREVIOUS_PATCHED_IMAGE_R1" ] || [ "$image" = "$PREVIOUS_PATCHED_IMAGE_R2" ] \
    || [ "$image" = "$PREVIOUS_PATCHED_IMAGE_R3" ]; then
    info "Upgrading the previously installed travel fix..."
  elif [ "$image" != "$OFFICIAL_IMAGE" ]; then
    fail "This fix only supports ${OFFICIAL_IMAGE}. Current Director image: $image"
  fi
  prepare_install_state
  ensure_shared_auth_secret

  if ! ctr images inspect "$PATCHED_IMAGE" >/dev/null 2>&1; then
    build_patched_image
  else
    info "Using the existing locally generated compatibility image."
  fi

  info "Applying the travel fix to ${BG_NAME}..."
  patch_battlegroup_image "$PATCHED_IMAGE"
  [ "$(current_image)" = "$PATCHED_IMAGE" ] || fail "The battlegroup did not retain the patched Director image."
  write_state
  info "Director travel fix installed successfully."
  resume_battlegroup
}

remove_fix() {
  local image
  discover_battlegroup
  image="$(current_image)"
  require_stopped

  if [ "$image" = "$PATCHED_IMAGE" ] || [ "$image" = "$PREVIOUS_PATCHED_IMAGE_R1" ] \
    || [ "$image" = "$PREVIOUS_PATCHED_IMAGE_R2" ] || [ "$image" = "$PREVIOUS_PATCHED_IMAGE_R3" ]; then
    info "Restoring the official Director image..."
    patch_battlegroup_image "$OFFICIAL_IMAGE"
  elif [ "$image" = "$OFFICIAL_IMAGE" ]; then
    info "The official Director image is already active."
  else
    info "A different Director version is active; it will not be changed: $image"
  fi

  sudo rm -f "$STATE_FILE"
  kubectl delete secret "$AUTH_SECRET_NAME" -n "$BG_NAMESPACE" --ignore-not-found >/dev/null
  ctr images rm "$PATCHED_IMAGE" >/dev/null 2>&1 || true
  ctr images rm "$PREVIOUS_PATCHED_IMAGE_R1" >/dev/null 2>&1 || true
  ctr images rm "$PREVIOUS_PATCHED_IMAGE_R2" >/dev/null 2>&1 || true
  ctr images rm "$PREVIOUS_PATCHED_IMAGE_R3" >/dev/null 2>&1 || true
  info "Director travel fix removed."
}

show_status() {
  local image phase requested_stop desired_state
  discover_battlegroup
  image="$(current_image)"
  phase="$(current_phase)"
  requested_stop="$(kubectl get battlegroup "$BG_NAME" -n "$BG_NAMESPACE" \
    -o jsonpath='{.spec.stop}')"
  if [ "$requested_stop" = "true" ]; then
    desired_state="Stopped"
  else
    desired_state="Running"
  fi
  info "Battlegroup: ${BG_NAME}"
  info "Desired state: $desired_state"
  info "Reported phase: ${phase:-Unknown}"
  info "Director image: $image"
  if [ "$image" = "$PATCHED_IMAGE" ]; then
    info "Travel fix: Installed"
  elif [ "$image" = "$PREVIOUS_PATCHED_IMAGE_R1" ] || [ "$image" = "$PREVIOUS_PATCHED_IMAGE_R2" ] \
    || [ "$image" = "$PREVIOUS_PATCHED_IMAGE_R3" ]; then
    info "Travel fix: Update Available"
  elif [ "$image" = "$OFFICIAL_IMAGE" ]; then
    info "Travel fix: Not Installed (affected Funcom version)"
  elif [[ "$image" == "${OFFICIAL_REPOSITORY}:"* ]]; then
    info "Travel fix: Not Required For This Director Version"
  else
    info "Travel fix: Unknown Custom Director Image"
  fi
  if auth_secret_exists; then
    info "Shared travel authentication: Configured"
  else
    info "Shared travel authentication: Missing"
  fi
}

require_command sudo
require_command jq
require_command awk
require_command tar
require_command gzip
require_command sha256sum
require_command mountpoint
require_command getent
require_command od
require_command tr
require_command base64
require_command battlegroup
sudo -v

case "${1:-install}" in
  install) install_fix ;;
  remove|uninstall) remove_fix ;;
  status) show_status ;;
  *) fail "Usage: $0 [install|status|remove]" ;;
esac
