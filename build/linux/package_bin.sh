#!/usr/bin/env bash
# shellcheck disable=SC1091

set -ex

if [[ "${CI_BUILD}" == "no" ]]; then
  exit 1
fi

# include common functions
. ./utils.sh

# The focal community-arch build containers ship an older Node (< 22.6) that
# rejects `--experimental-strip-types` — but the cortexide gulpfile is .ts and
# the `npm run gulp` script depends on type stripping. Install Node 22 (host
# arch = x64) into /tmp and prepend to PATH for these archs.
if [[ "${VSCODE_ARCH}" == "loong64" ]] || [[ "${VSCODE_ARCH}" == "riscv64" ]] || [[ "${VSCODE_ARCH}" == "ppc64le" ]] || [[ "${VSCODE_ARCH}" == "armhf" ]] || [[ "${VSCODE_ARCH}" == "arm64" ]]; then
  NODE22_VER="22.15.1"
  NODE22_DIR="/tmp/node-v${NODE22_VER}-linux-x64"
  if [[ ! -x "${NODE22_DIR}/bin/node" ]]; then
    echo "Installing Node ${NODE22_VER} (linux-x64 host binary) for build-host tooling..."
    curl -fsSL "https://nodejs.org/dist/v${NODE22_VER}/node-v${NODE22_VER}-linux-x64.tar.xz" -o /tmp/node22.tar.xz \
      && tar -xJf /tmp/node22.tar.xz -C /tmp \
      && rm -f /tmp/node22.tar.xz \
      && echo "Installed Node ${NODE22_VER} at ${NODE22_DIR}"
  fi
  if [[ -x "${NODE22_DIR}/bin/node" ]]; then
    export PATH="${NODE22_DIR}/bin:${PATH}"
    echo "Using Node $(node --version) from ${NODE22_DIR}"
  fi
fi

tar -xzf ./vscode.tar.gz

chown -R root:root vscode

cd vscode || { echo "'vscode' dir not found"; exit 1; }

# CortexIDE-specific: Clean up any stale processes and build artifacts
echo "Cleaning up processes and build artifacts..."
pkill -f "$(pwd)/out/main.js" || true
pkill -f "$(pwd)/out-build/main.js" || true

# Remove React build output to ensure clean state
# Note: React components are rebuilt here even though they may be in the tar.gz
# This ensures consistency across CI environments and handles any platform-specific build requirements
if [[ -d "src/vs/workbench/contrib/void/browser/react/out" ]]; then
  rm -rf src/vs/workbench/contrib/void/browser/react/out
fi
if [[ -d "src/vs/workbench/contrib/cortexide/browser/react/out" ]]; then
  rm -rf src/vs/workbench/contrib/cortexide/browser/react/out
fi

export VSCODE_PLATFORM='linux'
export VSCODE_SKIP_NODE_VERSION_CHECK=1
export VSCODE_SYSROOT_PREFIX='-glibc-2.28'
# Community Node.js builds for loong64/riscv64/ppc64le reject `--experimental-strip-types`
# in NODE_OPTIONS (only allowed on CLI for those forks). Pass it on individual `node`
# invocations that run .ts files instead.
if [[ "${VSCODE_ARCH}" == "loong64" ]] || [[ "${VSCODE_ARCH}" == "riscv64" ]] || [[ "${VSCODE_ARCH}" == "ppc64le" ]]; then
  export NODE_OPTIONS="--max-old-space-size=12288"
else
  export NODE_OPTIONS="--max-old-space-size=12288 --experimental-strip-types"
fi

# Skip sysroot download - CortexIDE doesn't need cross-compilation toolchains
# Standard builds work without sysroot, and it's causing checksum errors
if [[ "${VSCODE_ARCH}" == "x64" ]]; then
  export VSCODE_SKIP_SYSROOT=1
  export VSCODE_SKIP_SETUPENV=1
elif [[ "${VSCODE_ARCH}" == "arm64" || "${VSCODE_ARCH}" == "armhf" ]]; then
  export VSCODE_SKIP_SYSROOT=1
  export VSCODE_SKIP_SETUPENV=1
  export USE_GNUPP2A=1
elif [[ "${VSCODE_ARCH}" == "ppc64le" ]]; then
  export VSCODE_SYSROOT_REPOSITORY='VSCodium/vscode-linux-build-agent'
  export VSCODE_SYSROOT_VERSION='20240129-253798'
  export USE_GNUPP2A=1
  export ELECTRON_SKIP_BINARY_DOWNLOAD=1
  export PLAYWRIGHT_SKIP_BROWSER_DOWNLOAD=1
  export VSCODE_SKIP_SETUPENV=1
  export VSCODE_ELECTRON_REPOSITORY='lex-ibm/electron-ppc64le-build-scripts'
  # Check if electron.sh sets a version, otherwise use a known working version
  # The electron.sh script will override VSCODE_ELECTRON_TAG if it exists
  # lex-ibm/electron-ppc64le-build-scripts only has v34.2.0 available
  export VSCODE_ELECTRON_TAG='v34.2.0' # only version available in lex-ibm/electron-ppc64le-build-scripts
elif [[ "${VSCODE_ARCH}" == "riscv64" ]]; then
  export VSCODE_ELECTRON_REPOSITORY='riscv-forks/electron-riscv-releases'
  # Note: electron.sh will set this to v37.10.3.riscv1 (with .riscv1 suffix)
  export VSCODE_ELECTRON_TAG='v37.10.3.riscv1' # riscv-forks uses .riscv1 suffix
  export ELECTRON_SKIP_BINARY_DOWNLOAD=1
  export PLAYWRIGHT_SKIP_BROWSER_DOWNLOAD=1
  export VSCODE_SKIP_SETUPENV=1
elif [[ "${VSCODE_ARCH}" == "loong64" ]]; then
  export VSCODE_ELECTRON_REPOSITORY='darkyzhou/electron-loong64'
  # Check if electron.sh sets a version, otherwise use a known working version
  # The electron.sh script will override VSCODE_ELECTRON_TAG if it exists
  # darkyzhou/electron-loong64 only has v34.2.0 available
  export VSCODE_ELECTRON_TAG='v34.2.0' # only version available in darkyzhou/electron-loong64
  export ELECTRON_SKIP_BINARY_DOWNLOAD=1
  export PLAYWRIGHT_SKIP_BROWSER_DOWNLOAD=1
  export VSCODE_SKIP_SETUPENV=1
  # Skip postinstall scripts for unsupported packages on alternative architectures
  export SKIP_POSTINSTALL_SCRIPTS=1
fi

if [[ -f "../build/linux/${VSCODE_ARCH}/electron.sh" ]]; then
  # add newline at the end of the file
  echo "" >> build/checksums/electron.txt

  if [[ -f "../build/linux/${VSCODE_ARCH}/electron.sha256sums" ]]; then
    cat "../build/linux/${VSCODE_ARCH}/electron.sha256sums" >> build/checksums/electron.txt
  fi

  # shellcheck disable=SC1090
  source "../build/linux/${VSCODE_ARCH}/electron.sh"

  TARGET=$( npm config get target )

  # Only fails at different major versions.
  # ppc64le/loong64/riscv64 use community Electron builds that lag behind the upstream
  # version — allow any mismatch for these architectures (warning only).
  if [[ "${ELECTRON_VERSION%%.*}" != "${TARGET%%.*}" ]]; then
    if [[ "${VSCODE_ARCH}" == "loong64" ]] || [[ "${VSCODE_ARCH}" == "ppc64le" ]] || [[ "${VSCODE_ARCH}" == "riscv64" ]]; then
      echo "Warning: Using Electron ${ELECTRON_VERSION} for ${VSCODE_ARCH} (target is ${TARGET}) - community Electron build; version mismatch is expected"
    else
      # Fail the pipeline if electron target doesn't match what is used.
      echo "Electron ${VSCODE_ARCH} binary version doesn't match target electron version!"
      echo "Releases available at: https://github.com/${VSCODE_ELECTRON_REPOSITORY}/releases"
      exit 1
    fi
  fi

  if [[ "${ELECTRON_VERSION}" != "${TARGET}" ]]; then
    # Force version
    replace "s|target=\"${TARGET}\"|target=\"${ELECTRON_VERSION}\"|" .npmrc
  fi
fi

if [[ -d "../patches/linux/client/" ]]; then
  for file in "../patches/linux/client/"*.patch; do
    if [[ -f "${file}" ]]; then
      apply_patch "${file}"
    fi
  done
fi

if [[ -n "${USE_GNUPP2A}" ]]; then
  INCLUDES=$(cat <<EOF
{
  "target_defaults": {
    "conditions": [
      ["OS=='linux'", {
        'cflags_cc!': [ '-std=gnu++20' ],
        'cflags_cc': [ '-std=gnu++2a' ],
      }]
    ]
  }
}
EOF
)

  if [ ! -d "$HOME/.gyp" ]; then
    mkdir -p "$HOME/.gyp"
  fi

  echo "${INCLUDES}" > "$HOME/.gyp/include.gypi"
fi

# For alternative architectures, skip postinstall scripts to avoid unsupported platform errors
BUILD_NPM_CI_OPTS=""
if [[ "${VSCODE_ARCH}" == "riscv64" ]] || [[ "${VSCODE_ARCH}" == "ppc64le" ]] || [[ "${VSCODE_ARCH}" == "loong64" ]]; then
  BUILD_NPM_CI_OPTS="--ignore-scripts"
  echo "Skipping postinstall scripts for build dependencies on ${VSCODE_ARCH}"
fi

for i in {1..5}; do # try 5 times
  npm ci --prefix build ${BUILD_NPM_CI_OPTS} && break
  if [[ $i == 5 ]]; then
    echo "Npm install failed too many times" >&2
    exit 1
  fi
  echo "Npm install failed $i, trying again..."
done

# Install extension dependencies (same as in main build.sh)
echo "Installing extension dependencies..."
for ext_dir in extensions/*/; do
  if [[ -f "${ext_dir}package.json" ]] && [[ -f "${ext_dir}package-lock.json" ]]; then
    echo "Installing deps for $(basename "$ext_dir")..."
    (cd "$ext_dir" && npm ci --ignore-scripts) || echo "Skipped $(basename "$ext_dir")"
  fi
done

if [[ -z "${VSCODE_SKIP_SETUPENV}" ]]; then
  if [[ -n "${VSCODE_SKIP_SYSROOT}" ]]; then
    source ./build/azure-pipelines/linux/setup-env.sh --skip-sysroot
  else
    source ./build/azure-pipelines/linux/setup-env.sh
  fi
fi

# Electron 39+ headers require <source_location> (C++20, GCC 11+).
# focal containers ship with GCC 9/10 by default; try GCC 11 first, then 10.
if ! command -v g++-11 &>/dev/null; then
  echo "GCC 11 not found — attempting apt-get install g++-11..."
  apt-get install -yq g++-11 gcc-11 2>/dev/null || echo "Warning: apt-get install g++-11 failed"
fi
if command -v g++-11 &>/dev/null; then
  export CXX=g++-11 CC=gcc-11
  echo "Using GCC 11 for native module compilation"
elif command -v g++-10 &>/dev/null; then
  export CXX=g++-10 CC=gcc-10
  echo "Using GCC 10 for native module compilation"
else
  echo "Warning: GCC 11/10 not available; native module compilation may fail"
fi

# Cross-compile toolchain for armhf — without explicit AR/RANLIB the host x64
# `ar` writes archives that the armhf `ld` can't read (`archive has no index;
# run ranlib to add one`). deps.sh installs crossbuild-essential-armhf which
# provides the gnueabihf-prefixed binutils.
if [[ "${VSCODE_ARCH}" == "armhf" ]] && command -v arm-linux-gnueabihf-gcc &>/dev/null; then
  export CC=arm-linux-gnueabihf-gcc
  export CXX=arm-linux-gnueabihf-g++
  export AR=arm-linux-gnueabihf-ar
  export RANLIB=arm-linux-gnueabihf-ranlib
  export LD=arm-linux-gnueabihf-ld
  echo "Using arm-linux-gnueabihf toolchain for armhf cross-compile"
fi

# For alternative architectures, skip postinstall scripts to avoid unsupported platform errors
NPM_CI_OPTS=""
if [[ "${VSCODE_ARCH}" == "riscv64" ]] || [[ "${VSCODE_ARCH}" == "ppc64le" ]] || [[ "${VSCODE_ARCH}" == "loong64" ]]; then
  NPM_CI_OPTS="--ignore-scripts"
  echo "Skipping postinstall scripts for ${VSCODE_ARCH} (unsupported by some packages)"
fi

# Force preinstall.ts to run fully (bypass isUpToDate state-hash check).
# The compile-step artifact doesn't include node_modules/.postinstall-state,
# so preinstall normally re-runs anyway — but VSCODE_FORCE_INSTALL=1 makes
# this explicit and ensures installHeaders() is called on every packaging run.
export VSCODE_FORCE_INSTALL=1

# Pre-download Electron headers and apply the v8-source-location patch directly.
# The focal containers ship with npm >= 11.2 which preinstall.ts rejects (bailing
# silently before installHeaders()), and GCC 10 cannot compile <source_location>.
# Doing this here makes header patching independent of whether preinstall.ts runs.
ELECTRON_TARGET=$( grep -E '^target=' .npmrc 2>/dev/null | sed -E 's/.*"([^"]+)".*/\1/' )
ELECTRON_DISTURL=$( grep -E '^disturl=' .npmrc 2>/dev/null | sed -E 's/.*"([^"]+)".*/\1/' )
V8_PATCH="$( pwd )/build/npm/gyp/custom-headers/v8-source-location.patch"
if [[ -n "${ELECTRON_TARGET}" ]] && [[ -n "${ELECTRON_DISTURL}" ]] && [[ -f "${V8_PATCH}" ]]; then
  echo "Pre-downloading Electron ${ELECTRON_TARGET} headers from ${ELECTRON_DISTURL}..."
  # Use npm exec to run node-gyp (avoids needing it installed globally).
  npx --yes node-gyp@^11.2.0 install --dist-url "${ELECTRON_DISTURL}" "${ELECTRON_TARGET}" || \
    echo "Warning: node-gyp install failed; npm ci may still succeed by downloading on-demand"
  HEADERS_DIR="${HOME}/.cache/node-gyp/${ELECTRON_TARGET}/include/node"
  if [[ -f "${HEADERS_DIR}/v8-source-location.h" ]]; then
    echo "Applying v8-source-location.patch to ${HEADERS_DIR}..."
    set +e
    patch --forward -p0 -d "${HEADERS_DIR}" -i "${V8_PATCH}"
    PATCH_EXIT=$?
    set -e
    if [[ ${PATCH_EXIT} -eq 0 ]]; then
      echo "v8-source-location.patch applied successfully"
    elif [[ ${PATCH_EXIT} -eq 1 ]]; then
      echo "v8-source-location.patch already applied (skipping)"
    else
      echo "Warning: patch exited with code ${PATCH_EXIT}; build may fail"
    fi
  else
    echo "Warning: ${HEADERS_DIR}/v8-source-location.h not found; patch skipped"
  fi
else
  echo "Warning: cannot pre-patch Electron headers (target=${ELECTRON_TARGET}, disturl=${ELECTRON_DISTURL}, patch=${V8_PATCH})"
fi

for i in {1..5}; do # try 5 times
  npm ci ${NPM_CI_OPTS} && break
  if [[ $i -eq 5 ]]; then
    echo "Npm install failed too many times" >&2
    exit 1
  fi
  echo "Npm install failed $i, trying again..."
done

# Fix dependencies-generator to disable strict dependency checking.
# This prevents builds from failing when dependencies change slightly.
# Cortexide source now ships `.ts` (with optional .js.map remnant); handle both.
DEPS_GEN_FILE=""
for candidate in build/linux/dependencies-generator.ts build/linux/dependencies-generator.js; do
  if [[ -f "${candidate}" ]]; then
    DEPS_GEN_FILE="${candidate}"
    break
  fi
done
if [[ -n "${DEPS_GEN_FILE}" ]]; then
  echo "Fixing ${DEPS_GEN_FILE} to disable strict dependency checking..."
  DEPS_GEN_FILE="${DEPS_GEN_FILE}" node -e "
    const fs = require('fs');
    const path = process.env.DEPS_GEN_FILE;
    let content = fs.readFileSync(path, 'utf8');
    let modified = false;

    // Match either 'const FAIL_BUILD_FOR_NEW_DEPENDENCIES = true' (JS)
    // or 'const FAIL_BUILD_FOR_NEW_DEPENDENCIES: boolean = true' (TS).
    if (/FAIL_BUILD_FOR_NEW_DEPENDENCIES\s*(:\s*boolean\s*)?=\s*true/.test(content)) {
      content = content.replace(
        /FAIL_BUILD_FOR_NEW_DEPENDENCIES(\s*:\s*boolean\s*)?=\s*true/g,
        (_m, ty) => 'FAIL_BUILD_FOR_NEW_DEPENDENCIES' + (ty || '') + '= false'
      );
      modified = true;
    }

    if (modified) {
      fs.writeFileSync(path, content, 'utf8');
      console.log('✓ Set FAIL_BUILD_FOR_NEW_DEPENDENCIES to false');
    } else {
      console.log('✓ FAIL_BUILD_FOR_NEW_DEPENDENCIES already false or not found');
    }
  " || echo "Warning: Failed to fix dependencies-generator, continuing..."
fi

# Apply fixes for alternative architectures after npm install
if [[ "${VSCODE_ARCH}" == "riscv64" ]] || [[ "${VSCODE_ARCH}" == "ppc64le" ]] || [[ "${VSCODE_ARCH}" == "loong64" ]]; then
  echo "Applying fixes for ${VSCODE_ARCH} architecture support..."
  bash "../build/linux/fix-dependencies-generator.sh" || echo "Warning: Fix script failed, continuing..."
fi

node --experimental-strip-types build/azure-pipelines/distro/mixin-npm.ts 2>/dev/null || \
  node build/azure-pipelines/distro/mixin-npm 2>/dev/null || \
  echo "mixin-npm not found, skipping distro npm mixin..."

# CortexIDE: Build React components before packaging
echo "Building React components for Linux ${VSCODE_ARCH}..."

# Verify React build dependencies are installed.
# tsup is a real devDependency in cortexide's package.json. scope-tailwind is
# fetched on demand via `npx scope-tailwind ...` inside react/build.js, so it
# may or may not be in node_modules — don't gate on it.
if [[ ! -d "node_modules/tsup" ]]; then
  echo "ERROR: React build dependency tsup missing!"
  echo "  tsup: ✗ MISSING"
  echo "This should not happen - npm ci should have installed devDependencies."
  exit 1
fi

# Verify build.js exists
REACT_BUILD_JS="src/vs/workbench/contrib/cortexide/browser/react/build.js"
if [[ ! -f "${REACT_BUILD_JS}" ]]; then
  echo "ERROR: React build.js not found at ${REACT_BUILD_JS}"
  exit 1
fi

# Run React build - fail properly if it errors
npm run buildreact

# Package the Linux application
echo "Packaging Linux ${VSCODE_ARCH} application..."
# Ensure environment variables are exported for Node.js process
export VSCODE_ELECTRON_REPOSITORY
export VSCODE_ELECTRON_TAG

# For alternative architectures, ensure correct Electron versions are used
# This safeguard prevents any override that might happen between initial export and gulp command
if [[ "${VSCODE_ARCH}" == "loong64" ]]; then
  export VSCODE_ELECTRON_TAG='v34.2.0'
  export VSCODE_ELECTRON_REPOSITORY='darkyzhou/electron-loong64'
elif [[ "${VSCODE_ARCH}" == "ppc64le" ]]; then
  export VSCODE_ELECTRON_TAG='v34.2.0'
  export VSCODE_ELECTRON_REPOSITORY='lex-ibm/electron-ppc64le-build-scripts'
elif [[ "${VSCODE_ARCH}" == "riscv64" ]]; then
  # riscv64 uses v37.10.3.riscv1 (note the .riscv1 suffix)
  export VSCODE_ELECTRON_TAG='v37.10.3.riscv1'
  export VSCODE_ELECTRON_REPOSITORY='riscv-forks/electron-riscv-releases'
fi

echo "Environment variables for Electron:"
echo "  VSCODE_ELECTRON_REPOSITORY=${VSCODE_ELECTRON_REPOSITORY}"
echo "  VSCODE_ELECTRON_TAG=${VSCODE_ELECTRON_TAG}"

	# Apply electron-custom-repo patch if it exists.
	# This patch allows gulp to use VSCODE_ELECTRON_REPOSITORY/VSCODE_ELECTRON_TAG env vars.
	# Only needed for community archs that use custom Electron builds.
	# Skip the patch entirely when cortexide's gulpfile.vscode.ts already has electronOverride
	# (which it does as of the upstream fix) — patching the .js variant doesn't apply.
	if [[ -f "build/gulpfile.vscode.ts" ]] && grep -q "electronOverride" build/gulpfile.vscode.ts 2>/dev/null; then
		echo "✓ gulpfile.vscode.ts already supports electronOverride env vars natively"
	elif [[ -f "../patches/linux/electron-custom-repo-idempotent.patch" ]] && \
	   { [[ "${VSCODE_ARCH}" == "ppc64le" ]] || [[ "${VSCODE_ARCH}" == "riscv64" ]] || [[ "${VSCODE_ARCH}" == "loong64" ]]; }; then
		# Verify the patch is correctly applied - check for electronOverride code
		# The main repo already has electronOverride code in a different structure
		# Check for: electronOverride variable AND its usage in electron() call
		# The main repo uses: ...(hasElectronOverride ? electronOverride : {}) or ...electronOverride
		# We check for electronOverride variable AND VSCODE_ELECTRON_TAG usage AND electron pipe usage
		if ! grep -q "electronOverride" build/gulpfile.vscode.js 2>/dev/null || \
		   ! grep -q "process.env.VSCODE_ELECTRON_TAG" build/gulpfile.vscode.js 2>/dev/null || \
		   ! grep -qE "\.pipe\(electron\(\{.*electronOverride|\.pipe\(electron\(\{.*hasElectronOverride" build/gulpfile.vscode.js 2>/dev/null; then
			echo "Applying electron-custom-repo patch (electronOverride code not found or incorrect structure)..."
			apply_patch "../patches/linux/electron-custom-repo-idempotent.patch" || {
				echo "WARNING: electron-custom-repo patch failed to apply, attempting direct fix..."
			}
			# Verify patch was applied correctly - check for electronOverride code
			# The main repo uses: ...(hasElectronOverride ? electronOverride : {}) or ...electronOverride
			if ! grep -q "electronOverride" build/gulpfile.vscode.js 2>/dev/null || \
			   ! grep -q "process.env.VSCODE_ELECTRON_TAG" build/gulpfile.vscode.js 2>/dev/null || \
			   ! grep "\.pipe(electron({" build/gulpfile.vscode.js 2>/dev/null | grep -q "electronOverride\|hasElectronOverride" 2>/dev/null; then
				echo "Patch verification failed, applying direct fix to gulpfile.vscode.js..."
				# Apply the fix directly using Node.js (similar to REH fix)
				node -e "
					const fs = require('fs');
					const path = './build/gulpfile.vscode.js';
					let content = fs.readFileSync(path, 'utf8');

					// Check if fix is needed
					if (!content.includes('typeof electronOverride === \\'undefined\\'') && content.includes('.pipe(electron({')) {
						// Find the electron pipe call and add electronOverride before it
						const electronPipeRegex = /(\s+\.pipe\(filter\(\[.*?\]\)\)[^}]*?)(\.pipe\(electron\(\{ \.\.\.config,)/s;
						if (electronPipeRegex.test(content)) {
							// Add electronOverride code before the electron pipe
							content = content.replace(
								/(\s+\.pipe\(filter\(\[.*?\]\)\)[^}]*?)(\.pipe\(electron\(\{ \.\.\.config,)/s,
								'\$1\n\t\t// Support custom Electron repositories for alternative architectures\n\t\t// Only add if not already present to avoid duplicate declaration\n\t\tif (typeof electronOverride === \\'undefined\\') {\n\t\t\tvar electronOverride = {};\n\t\t\tif (process.env.VSCODE_ELECTRON_REPOSITORY) {\n\t\t\t\t// official electron doesn\\'t support all arch, override the repo with `VSCODE_ELECTRON_REPOSITORY`.\n\t\t\t\telectronOverride.repo = process.env.VSCODE_ELECTRON_REPOSITORY;\n\t\t\t}\n\n\t\t\tif (process.env.VSCODE_ELECTRON_TAG) {\n\t\t\t\telectronOverride.tag = process.env.VSCODE_ELECTRON_TAG;\n\t\t\t}\n\t\t}\n\n\t\t\$2 ...electronOverride,'
							);

							fs.writeFileSync(path, content, 'utf8');
							console.log('✓ electron-custom-repo fix applied successfully');
						} else {
							console.log('⚠ Could not find electron pipe call to fix');
							process.exit(1);
						}
					} else if (content.includes('typeof electronOverride === \\'undefined\\'')) {
						console.log('✓ electron-custom-repo already applied');
					} else {
						console.log('⚠ electron-custom-repo fix not needed (code structure different)');
						process.exit(1);
					}
				" || {
					echo "ERROR: Failed to apply electron-custom-repo fix!"
					echo "This is required for alternative architectures (ppc64le, loong64, riscv64)"
					exit 1
				}

				# Verify fix was applied - check for electronOverride code (any structure)
				if ! grep -q "electronOverride" build/gulpfile.vscode.js 2>/dev/null || \
				   ! grep -q "process.env.VSCODE_ELECTRON_TAG" build/gulpfile.vscode.js 2>/dev/null || \
				   ! grep "\.pipe(electron({" build/gulpfile.vscode.js 2>/dev/null | grep -q "electronOverride\|hasElectronOverride" 2>/dev/null; then
					echo "ERROR: electron-custom-repo fix verification failed!"
					echo "The fix may not match the current gulpfile.vscode.js structure"
					exit 1
				fi
				echo "✓ electron-custom-repo fix verified"
			else
				echo "✓ electron-custom-repo patch applied and verified"
			fi
		else
			echo "✓ electron-custom-repo patch already correctly applied"
		fi
	fi

# Ensure dependencies-generator has FAIL_BUILD_FOR_NEW_DEPENDENCIES set to false.
# This needs to be done right before the gulp command since the file might be regenerated.
# Handles both .ts (current cortexide) and .js (older builds) variants.
DEPS_GEN_FILE=""
for candidate in build/linux/dependencies-generator.ts build/linux/dependencies-generator.js; do
  if [[ -f "${candidate}" ]]; then
    DEPS_GEN_FILE="${candidate}"
    break
  fi
done
if [[ -n "${DEPS_GEN_FILE}" ]]; then
  echo "Ensuring ${DEPS_GEN_FILE} has strict checking disabled..."
  DEPS_GEN_FILE="${DEPS_GEN_FILE}" node -e "
    const fs = require('fs');
    const path = process.env.DEPS_GEN_FILE;
    let content = fs.readFileSync(path, 'utf8');
    if (/FAIL_BUILD_FOR_NEW_DEPENDENCIES\s*(:\s*boolean\s*)?=\s*true/.test(content)) {
      content = content.replace(
        /FAIL_BUILD_FOR_NEW_DEPENDENCIES(\s*:\s*boolean\s*)?=\s*true/g,
        (_m, ty) => 'FAIL_BUILD_FOR_NEW_DEPENDENCIES' + (ty || '') + '= false'
      );
      fs.writeFileSync(path, content, 'utf8');
      console.log('✓ Set FAIL_BUILD_FOR_NEW_DEPENDENCIES to false (before gulp)');
    }
  " || echo "Warning: Failed to fix dependencies-generator before gulp, continuing..."
fi

npm run gulp "vscode-linux-${VSCODE_ARCH}-min-ci"

if [[ -f "../build/linux/${VSCODE_ARCH}/ripgrep.sh" ]]; then
  bash "../build/linux/${VSCODE_ARCH}/ripgrep.sh" "../VSCode-linux-${VSCODE_ARCH}/resources/app/node_modules"
fi

find "../VSCode-linux-${VSCODE_ARCH}" -print0 | xargs -0 touch -c

# Fix Rust unused imports before building CLI
# Note: We're already in the vscode directory (cd vscode at line 17)
if [[ -f "../build/linux/fix-rust-imports.sh" ]]; then
  echo "Applying Rust import fixes..."
  bash "../build/linux/fix-rust-imports.sh"
fi

. ../build_cli.sh

cd ..
