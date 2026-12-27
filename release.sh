#!/usr/bin/env bash
# shellcheck disable=SC1091

set -ex

# Allow custom token variable to drive releases without requiring GITHUB_TOKEN
if [[ -z "${GITHUB_TOKEN}" && -n "${RELEASE_GITHUB_TOKEN}" ]]; then
  export GITHUB_TOKEN="${RELEASE_GITHUB_TOKEN}"
fi

if [[ -z "${GH_TOKEN}" ]] && [[ -z "${GITHUB_TOKEN}" ]] && [[ -z "${GH_ENTERPRISE_TOKEN}" ]] && [[ -z "${GITHUB_ENTERPRISE_TOKEN}" ]]; then
  echo "Will not release because no GITHUB_TOKEN defined"
  exit
fi

REPOSITORY_OWNER="${ASSETS_REPOSITORY/\/*/}"
REPOSITORY_NAME="${ASSETS_REPOSITORY/*\//}"

npm install -g github-release-cli

# Probe the binaries repo with the active token BEFORE doing any work.
# Without this check, an expired/revoked RELEASE_GITHUB_TOKEN slips past
# `gh release view` (whose 401 body doesn't contain "release not found"),
# we skip release creation, then hit the upload retry loop and burn ~50min
# per job pretending a network blip will fix bad credentials. See:
#   stable-linux 26356903381, stable-windows 26356902896 — both 401.
echo "+ verifying token has write access to ${ASSETS_REPOSITORY}"
PROBE_HTTP_CODE=$( gh api -i "repos/${ASSETS_REPOSITORY}" --jq '.permissions.push // false' 2>&1 | head -n 1 | awk '{print $2}' || true )
PROBE_PUSH=$( gh api "repos/${ASSETS_REPOSITORY}" --jq '.permissions.push // false' 2>/dev/null || echo "auth_failed" )
if [[ "${PROBE_PUSH}" == "auth_failed" ]]; then
  echo "::error::Cannot authenticate to ${ASSETS_REPOSITORY}."
  echo "  The token in GITHUB_TOKEN/RELEASE_GITHUB_TOKEN was rejected (HTTP ${PROBE_HTTP_CODE:-unknown})."
  echo "  Rotate the RELEASE_GITHUB_TOKEN repo secret with a PAT that has 'contents: write'"
  echo "  on both ${ASSETS_REPOSITORY} and ${VERSIONS_REPOSITORY}, then re-dispatch the workflow."
  exit 1
fi
if [[ "${PROBE_PUSH}" != "true" ]]; then
  echo "::error::Token authenticated but lacks push access to ${ASSETS_REPOSITORY}."
  echo "  permissions.push=${PROBE_PUSH}. Grant write access or use a PAT with 'contents: write'."
  exit 1
fi
echo "+ token OK"

if [[ $( gh release view "${RELEASE_VERSION}" --repo "${ASSETS_REPOSITORY}" 2>&1 ) =~ "release not found" ]]; then
  echo "Creating release '${RELEASE_VERSION}'"

  # Choose target branch for the release in the binaries repo
  TARGET_BRANCH="${RELEASE_TARGET_BRANCH:-main}"

  if [[ "${VSCODE_QUALITY}" == "insider" ]]; then
    NOTES="update vscode to [${MS_COMMIT}](https://github.com/microsoft/vscode/tree/${MS_COMMIT})"

    gh release create "${RELEASE_VERSION}" --repo "${ASSETS_REPOSITORY}" --title "${CORTEX_VERSION}" --notes "${NOTES}" --target "${TARGET_BRANCH}"
  else
    gh release create "${RELEASE_VERSION}" --repo "${ASSETS_REPOSITORY}" --title "${CORTEX_VERSION}" --generate-notes --target "${TARGET_BRANCH}"

    . ./utils.sh

    RELEASE_NOTES=$( gh release view "${RELEASE_VERSION}" --repo "${ASSETS_REPOSITORY}" --json "body" --jq ".body" )

    replace "s|MS_TAG_SHORT|$( echo "${MS_TAG//./_}" | cut -d'_' -f 1,2 )|" release_notes.txt
    replace "s|MS_TAG|${MS_TAG}|" release_notes.txt
    replace "s|RELEASE_VERSION|${RELEASE_VERSION}|g" release_notes.txt
    replace "s|CORTEX_VERSION|${CORTEX_VERSION}|g" release_notes.txt
    replace "s|RELEASE_NOTES|${RELEASE_NOTES//$'\n'/\\n}|" release_notes.txt

    gh release edit "${RELEASE_VERSION}" --repo "${ASSETS_REPOSITORY}" --notes-file release_notes.txt
  fi
fi

cd assets

shopt -s nullglob
ASSET_FILES=( * )
shopt -u nullglob
HAS_PAYLOAD=0
for FILE in "${ASSET_FILES[@]}"; do
  if [[ -f "${FILE}" ]] && [[ "${FILE}" != *.sha1 ]] && [[ "${FILE}" != *.sha256 ]]; then
    HAS_PAYLOAD=1
    break
  fi
done
if [[ "${HAS_PAYLOAD}" -eq 0 ]]; then
  echo "::error::No release assets found in assets/. Refusing to publish an empty Remote SSH/server payload."
  exit 1
fi

set +e

for FILE in *; do
  if [[ -f "${FILE}" ]] && [[ "${FILE}" != *.sha1 ]] && [[ "${FILE}" != *.sha256 ]]; then
    echo "::group::Uploading '${FILE}' at $( date "+%T" )"
    gh release upload --repo "${ASSETS_REPOSITORY}" "${RELEASE_VERSION}" "${FILE}" "${FILE}.sha1" "${FILE}.sha256"

    EXIT_STATUS=$?
    echo "exit: ${EXIT_STATUS}"

    if (( "${EXIT_STATUS}" )); then
      for (( i=0; i<10; i++ )); do
        github-release delete --owner "${REPOSITORY_OWNER}" --repo "${REPOSITORY_NAME}" --tag "${RELEASE_VERSION}" "${FILE}" "${FILE}.sha1" "${FILE}.sha256"

        sleep $(( 15 * (i + 1)))

        echo "RE-Uploading '${FILE}' at $( date "+%T" )"
        gh release upload --repo "${ASSETS_REPOSITORY}" "${RELEASE_VERSION}" "${FILE}" "${FILE}.sha1" "${FILE}.sha256"

        EXIT_STATUS=$?
        echo "exit: ${EXIT_STATUS}"

        if ! (( "${EXIT_STATUS}" )); then
          break
        fi
      done
      echo "exit: ${EXIT_STATUS}"

      if (( "${EXIT_STATUS}" )); then
        echo "'${FILE}' hasn't been uploaded!"

        github-release delete --owner "${REPOSITORY_OWNER}" --repo "${REPOSITORY_NAME}" --tag "${RELEASE_VERSION}" "${FILE}" "${FILE}.sha1" "${FILE}.sha256"

        exit 1
      fi
    fi

    echo "::endgroup::"
  fi
done

cd ..
