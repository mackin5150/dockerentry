#!/usr/bin/env bash
# Android development setup for Ubuntu/Debian on GB10 ARM64 (and x86_64).
# Run as the intended developer: bash scripts/install-android-arm64.sh
set -eo pipefail

ANDROID_HOME="${ANDROID_HOME:-/opt/android-sdk}"
ANDROID_API="${ANDROID_API:-34}"
BUILD_TOOLS="${BUILD_TOOLS:-34.0.0}"
GRADLE_VERSION="${GRADLE_VERSION:-8.10.2}"
CLI_VERSION="11076708"
CLI_SHA256="2d2d50857e4eb553af5a6dc3ad507a17adf43d115264b1afc116f95c92e5e258"
export ANDROID_HOME ANDROID_SDK_ROOT="$ANDROID_HOME" DEBIAN_FRONTEND=noninteractive
ROOT=()
if [[ $EUID -ne 0 ]]; then ROOT=(sudo); fi

echo "[1/8] Installing native dependencies ($(uname -m))..."
"${ROOT[@]}" apt-get update
"${ROOT[@]}" apt-get install -y curl wget zip unzip git ca-certificates file build-essential openjdk-17-jdk aapt aidl zipalign adb
JAVA_HOME="/usr/lib/jvm/java-17-openjdk-$(dpkg --print-architecture)"
test -x "$JAVA_HOME/bin/java"
export JAVA_HOME PATH="$JAVA_HOME/bin:$PATH"

echo "[2/8] Installing SDKMAN..."
export SDKMAN_DIR="${SDKMAN_DIR:-$HOME/.sdkman}"
if [[ ! -f "$SDKMAN_DIR/bin/sdkman-init.sh" ]]; then
    curl -fsSL "https://get.sdkman.io?ci=true" | bash
fi
source "$SDKMAN_DIR/bin/sdkman-init.sh"
export sdkman_auto_answer=true

echo "[3/8] Installing Gradle $GRADLE_VERSION..."
if [[ ! -x "$SDKMAN_DIR/candidates/gradle/$GRADLE_VERSION/bin/gradle" ]]; then
    sdk install gradle "$GRADLE_VERSION"
fi
sdk default gradle "$GRADLE_VERSION"
export JAVA_HOME="/usr/lib/jvm/java-17-openjdk-$(dpkg --print-architecture)"
export PATH="$JAVA_HOME/bin:$PATH"

echo "[4/8] Installing Android command-line tools..."
"${ROOT[@]}" mkdir -p "$ANDROID_HOME/cmdline-tools"
"${ROOT[@]}" chown -R "$(id -u):$(id -g)" "$ANDROID_HOME"
if [[ ! -x "$ANDROID_HOME/cmdline-tools/latest/bin/sdkmanager" ]]; then
    TMP_DIR="$(mktemp -d)"
    trap 'rm -rf "$TMP_DIR"' EXIT
    curl -fL --retry 3 "https://dl.google.com/android/repository/commandlinetools-linux-${CLI_VERSION}_latest.zip" -o "$TMP_DIR/cli.zip"
    printf "%s  %s\n" "$CLI_SHA256" "$TMP_DIR/cli.zip" | sha256sum -c -
    unzip -q "$TMP_DIR/cli.zip" -d "$TMP_DIR"
    mkdir -p "$ANDROID_HOME/cmdline-tools/latest"
    cp -a "$TMP_DIR/cmdline-tools/." "$ANDROID_HOME/cmdline-tools/latest/"
fi
SDKMANAGER="$ANDROID_HOME/cmdline-tools/latest/bin/sdkmanager"
export PATH="$ANDROID_HOME/cmdline-tools/latest/bin:$PATH"

echo "[5/8] Accepting licenses and installing SDK packages..."
# Disable pipefail here only: yes normally receives SIGPIPE.
set +o pipefail
yes | "$SDKMANAGER" --sdk_root="$ANDROID_HOME" --licenses
set -o pipefail
"$SDKMANAGER" --sdk_root="$ANDROID_HOME" "platform-tools" "platforms;android-${ANDROID_API}" "build-tools;${BUILD_TOOLS}"

echo "[6/8] Configuring AAPT2..."
AAPT2=""
SDK_AAPT2="$ANDROID_HOME/build-tools/$BUILD_TOOLS/aapt2"
if [[ -x "$SDK_AAPT2" ]] && "$SDK_AAPT2" version >/dev/null 2>&1; then
    AAPT2="$SDK_AAPT2"
elif command -v box64 >/dev/null && [[ -x "$SDK_AAPT2" ]]; then
    mkdir -p "$HOME/.local/bin"
    printf '#!/usr/bin/env bash\nexec %q %q "$@"\n' "$(command -v box64)" "$SDK_AAPT2" > "$HOME/.local/bin/aapt2-box64"
    chmod +x "$HOME/.local/bin/aapt2-box64"
    if "$HOME/.local/bin/aapt2-box64" version >/dev/null 2>&1; then
        AAPT2="$HOME/.local/bin/aapt2-box64"
    fi
fi
# Prefer SDK-matched tools; fall back to the native distro version.
if [[ -z "$AAPT2" ]]; then
    for candidate in /usr/bin/aapt2 /usr/lib/android-sdk/build-tools/debian/aapt2; do
        if [[ -x "$candidate" ]] && "$candidate" version >/dev/null 2>&1; then
            AAPT2="$candidate"
            echo "WARNING: Native distro AAPT2 may be older than your Android Gradle plugin expects."
            break
        fi
    done
fi
if [[ -n "$AAPT2" ]]; then
    mkdir -p "$HOME/.gradle"
    touch "$HOME/.gradle/gradle.properties"
    sed -i '/^[[:space:]]*android\.aapt2FromMavenOverride[[:space:]]*=/d' "$HOME/.gradle/gradle.properties"
    printf "android.aapt2FromMavenOverride=%s\n" "$AAPT2" >> "$HOME/.gradle/gradle.properties"
else
    echo "WARNING: No working AAPT2 found. Install or configure Box64 and rerun." >&2
fi

echo "[7/8] Configuring Bash and Fish..."
mkdir -p "$HOME/.config/android" "$HOME/.config/fish/conf.d"
cat > "$HOME/.config/android/environment.sh" <<EOF
export JAVA_HOME="$JAVA_HOME"
export ANDROID_HOME="$ANDROID_HOME"
export ANDROID_SDK_ROOT="$ANDROID_HOME"
export GRADLE_HOME="$SDKMAN_DIR/candidates/gradle/current"
export PATH="\$JAVA_HOME/bin:\$GRADLE_HOME/bin:\$ANDROID_HOME/cmdline-tools/latest/bin:\$PATH:\$ANDROID_HOME/platform-tools"
EOF
touch "$HOME/.bashrc"
BASH_ENTRY='source "$HOME/.config/android/environment.sh"'
grep -qxF "$BASH_ENTRY" "$HOME/.bashrc" || printf "%s\n" "$BASH_ENTRY" >> "$HOME/.bashrc"
cat > "$HOME/.config/fish/conf.d/android.fish" <<EOF
set -gx JAVA_HOME "$JAVA_HOME"
set -gx ANDROID_HOME "$ANDROID_HOME"
set -gx ANDROID_SDK_ROOT "$ANDROID_HOME"
set -gx GRADLE_HOME "$SDKMAN_DIR/candidates/gradle/current"
fish_add_path \$JAVA_HOME/bin
fish_add_path \$GRADLE_HOME/bin
fish_add_path \$ANDROID_HOME/cmdline-tools/latest/bin
fish_add_path --append \$ANDROID_HOME/platform-tools
EOF
source "$HOME/.config/android/environment.sh"

echo "[8/8] Verifying installation..."
java -version
gradle --version
"$SDKMANAGER" --version
/usr/bin/adb version
aapt version
test -f "$ANDROID_HOME/platforms/android-$ANDROID_API/android.jar"
if [[ -z "$AAPT2" ]]; then
    echo "FAIL: AAPT2 needs attention." >&2
    exit 1
fi
"$AAPT2" version
echo "Android tools installed: SDK=$ANDROID_HOME API=$ANDROID_API Gradle=$GRADLE_VERSION AAPT2=$AAPT2"
echo "Note: AIDL, zipalign and other SDK native binaries may require Box64 or native replacements for specific projects."
echo "Reload your shell, then build your project with: bash gradlew assembleDebug --no-daemon"
