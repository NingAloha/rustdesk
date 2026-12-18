# 全平台本地编译指南（Full & Controller-Only）

本指南完全对齐仓库当前 CI 配置（`.github/workflows/desktop-release.yml`、`.github/workflows/flutter-build.yml`、`.github/workflows/bridge.yml` 与 `build.py`），涵盖 **Android（WSL2）**、**Linux（WSL2）**、**Windows（宿主机）** 和 **macOS（真 Mac）** 四个平台的完整本地构建流程。

> **安全提醒**：文中涉及的自建服务器地址与公钥均使用占位符，请仅在本地终端环境变量中赋值，**严禁写入并提交到任何源码或文档文件**。

---

## 0. 通用前置与全局约定

### 0.1 工具链版本总览（与仓库 CI 锁定一致）

| 目标平台 | 编译环境 | Rust | Flutter | vcpkg Commit | 其他关键工具 |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **Android (`arm64-v8a`)** | WSL2 Ubuntu 24.04 | `1.75` | `3.24.5` | `9e593bb18ea69cc5095e012465dcd675a822ed0d` | NDK `r28c`、`cargo-ndk 3.1.2`、OpenJDK `17` |
| **Linux (`x86_64`)** | WSL2 Ubuntu 24.04 | `1.75` | `3.24.5` | `9e593bb18ea69cc5095e012465dcd675a822ed0d` | `clang`/`cmake`/`ninja`/`nasm`/GTK3 开发库 |
| **Windows (`x86_64`)** | Windows 宿主机 PowerShell | `1.75` | `3.24.5` (+定制引擎) | `9e593bb18ea69cc5095e012465dcd675a822ed0d` | VS 2022 Build Tools、LLVM `15.0.6`、Python 3 |
| **macOS (`aarch64`)** | 真 Mac 终端（Apple Silicon） | `1.81` | `3.44.9` | `9e593bb18ea69cc5095e012465dcd675a822ed0d` | Xcode、NASM `2.16.03`、`create-dmg`、`gnu-sed` |

> **为什么不同平台 Flutter/Rust 版本不同？**
> - `Rust 1.75` 是 Android / Linux / Windows 上游锁定版本；macOS 需要 `Rust 1.81`（`cidre` 依赖）。
> - `Flutter 3.24.5` 是 Android / Linux / Windows x64 锁定版本；macOS arm64 使用 `Flutter 3.44.9` 修复输入法崩溃，并依赖 `.github/patches/apply_flutter_3.44_source_patches.sh` 临时打补丁。

### 0.2 克隆源码与子模块（所有平台必做）

```bash
git clone --recursive https://github.com/NingAloha/rustdesk.git
cd rustdesk
# 如果之前已经 clone 但未拉取子模块（如 libs/hbb_common）：
git submodule update --init --recursive
```

> **WSL2 性能提醒**：请务必把代码仓库和 `vcpkg` 放在 WSL2 原生 Linux 文件系统内（如 `~/work/rustdesk`、`~/vcpkg`），**不要放在 `/mnt/c/...`**，否则跨文件系统 I/O 会导致编译慢 5–10 倍。

### 0.3 编译变体与自建服务器环境变量

本仓库通过编译期环境变量控制变体与内置默认服务器（`build.rs` 已声明 `cargo:rerun-if-env-changed`，切换环境变量后会自动重编 Rust）：

| 环境变量 | 说明 | 示例（占位符） |
| :--- | :--- | :--- |
| `RUSTDESK_CONTROLLER_ONLY` | 设为 `1` 编译 **Controller-only（纯控制端）**；不设置或置空编译 **Full（综合端）** | `1` 或不设置 |
| `RUSTDESK_RENDEZVOUS_SERVER` | 自建 ID 服务器域名或 IP（默认端口 `21116` 可省略；非默认端口写 `host:port`） | `rd.example.com` |
| `RUSTDESK_RELAY_SERVER` | 可选；独立中继服务器地址。留空则自动复用前者（带端口时自动 `+1`） | `relay.example.com`（可留空） |
| `RUSTDESK_RS_PUB_KEY` | 自建 `hbbs` 生成的 `id_ed25519.pub` 公钥内容 | `<YOUR_HBBS_PUBLIC_KEY>` |

> 以上变量通过 `config::DEFAULT_SETTINGS` 注入：不设置时保持原版公共服务器行为；设置后开箱直连自建服务器，且用户在「设置 → 网络」中仍可随时手动覆盖。

### 0.4 获取 `flutter_rust_bridge` 生成文件（所有平台通用）

仓库 gitignore 了 6 个 bridge 生成文件：
- `src/bridge_generated.rs`、`src/bridge_generated.io.rs`
- `flutter/lib/generated_bridge.dart`、`flutter/lib/generated_bridge.freezed.dart`
- `flutter/macos/Runner/bridge_generated.h`、`flutter/ios/Runner/bridge_generated.h`

只要你没有改动 `src/flutter_ffi.rs` 的 FFI 函数签名，**最省事的方式是直接从仓库最近一次成功的 GitHub Actions 构建下载现成 bridge 产物**（5 秒搞定）：

```bash
# 安装 GitHub CLI（gh）并登录后，在仓库根目录执行：
# 1) Android / Linux x86_64 / Windows x86_64（Flutter 3.24.5）用 bridge-artifact：
RUN_ID=$(gh run list -R NingAloha/rustdesk --workflow=desktop-release.yml --status=success --limit 1 --json databaseId --jq '.[0].databaseId')
gh run download -R NingAloha/rustdesk "$RUN_ID" -n bridge-artifact -D .

# 2) macOS aarch64（Flutter 3.44.9）用 bridge-artifact-flutter-3.44：
gh run download -R NingAloha/rustdesk "$RUN_ID" -n bridge-artifact-flutter-3.44 -D .
```

如果你修改了 `src/flutter_ffi.rs`，或离线需要本地重新生成 bridge（参考 `.github/workflows/bridge.yml`）：

```bash
# 仅在修改 FFI 签名或无 CI 产物时执行（需在 Linux/WSL2 或 macOS）：
cargo install cargo-expand --version 1.0.95 --locked
cargo install flutter_rust_bridge_codegen --version 1.80.1 --features "uuid" --locked

# 若为 Flutter 3.24.5 平台生成（需临时使用 Flutter 3.22.3）：
#   sed -i -e 's/extended_text: 14.0.0/extended_text: 13.0.0/g' flutter/pubspec.yaml
#   git apply .github/patches/flutter_3.22_bridge_pubspec.lock.diff
#   (cd flutter && flutter pub get --enforce-lockfile)
#   ~/.cargo/bin/flutter_rust_bridge_codegen \
#     --rust-input ./src/flutter_ffi.rs \
#     --dart-output ./flutter/lib/generated_bridge.dart \
#     --c-output ./flutter/macos/Runner/bridge_generated.h
#   cp ./flutter/macos/Runner/bridge_generated.h ./flutter/ios/Runner/bridge_generated.h
#   git checkout -- flutter/pubspec.yaml flutter/pubspec.lock
#
# 若为 macOS arm64（Flutter 3.44.9）生成：先运行 apply_flutter_3.44_source_patches.sh，
# 再执行上述 flutter pub get 与 flutter_rust_bridge_codegen 命令。
```

---

## 1. Android 端（`arm64-v8a` APK，在 WSL2 Ubuntu 编译）

适用设备：小米平板（HyperOS / MIUI）及所有 64 位 ARM Android 设备。

> **Controller-only 支持说明**：`flutter/lib/mobile/` 已原生支持 `bind.isOutgoingOnly()`。开启 `RUSTDESK_CONTROLLER_ONLY=1` 后，移动端自动隐藏「共享屏幕 / 聊天」等被控标签页与被控服务设置，仅保留设备列表与连接功能；`Full` 变体则保留完整控制+被控能力。

### 1.1 安装系统依赖与 Java 17

```bash
sudo apt-get update
sudo apt-get install -y \
  build-essential clang cmake curl gcc-multilib git g++ g++-multilib \
  libc6-dev libclang-dev libunwind-dev llvm-dev nasm ninja-build \
  openjdk-17-jdk-headless pkg-config unzip wget zip xz-utils

export JAVA_HOME=/usr/lib/jvm/java-17-openjdk-amd64
export PATH="$JAVA_HOME/bin:$PATH"
java -version
```

### 1.2 安装 Rust `1.75` 与 `cargo-ndk 3.1.2`

```bash
curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --default-toolchain 1.75.0
source "$HOME/.cargo/env"
rustup component add rustfmt
rustup target add aarch64-linux-android
cargo install cargo-ndk --version 3.1.2 --locked
```

### 1.3 安装 Android SDK、NDK `r28c` 与构建工具

```bash
export ANDROID_HOME="$HOME/Android/Sdk"
mkdir -p "$ANDROID_HOME/cmdline-tools"

# 下载官方 Android Command-line Tools
wget -O /tmp/cmdline-tools.zip https://dl.google.com/android/repository/commandlinetools-linux-11076708_latest.zip
unzip -q /tmp/cmdline-tools.zip -d /tmp/cmdline-tools-extract
mv /tmp/cmdline-tools-extract/cmdline-tools "$ANDROID_HOME/cmdline-tools/latest"
rm -rf /tmp/cmdline-tools.zip /tmp/cmdline-tools-extract

export PATH="$ANDROID_HOME/cmdline-tools/latest/bin:$ANDROID_HOME/platform-tools:$PATH"

# 接受许可并安装 SDK（compileSdkVersion=36）与 build-tools
yes | sdkmanager --licenses
sdkmanager "platform-tools" "platforms;android-36" "build-tools;36.0.0"

# 下载并解压锁定版本的 Android NDK r28c
wget -O /tmp/android-ndk-r28c-linux.zip https://dl.google.com/android/repository/android-ndk-r28c-linux.zip
unzip -q /tmp/android-ndk-r28c-linux.zip -d "$HOME/Android"
rm -f /tmp/android-ndk-r28c-linux.zip

export ANDROID_NDK_HOME="$HOME/Android/android-ndk-r28c"
export ANDROID_NDK_ROOT="$ANDROID_NDK_HOME"
```

### 1.4 安装 Flutter `3.24.5` 并打仓库补丁

```bash
mkdir -p "$HOME/sdks"
wget -O /tmp/flutter_3.24.5.tar.xz \
  https://storage.googleapis.com/flutter_infra_release/releases/stable/linux/flutter_linux_3.24.5-stable.tar.xz
echo "a7c82f551a9eae018e078f6bb186171e5a77920d35a3d75a61d9a593d0a9e4ae  /tmp/flutter_3.24.5.tar.xz" | sha256sum -c -
tar -xf /tmp/flutter_3.24.5.tar.xz -C "$HOME/sdks"
rm -f /tmp/flutter_3.24.5.tar.xz

export PATH="$HOME/sdks/flutter/bin:$PATH"
flutter config --android-sdk "$ANDROID_HOME"

# 应用 RustDesk 对 Flutter 3.24.5 的下拉过滤补丁（在仓库根目录执行）
(cd "$HOME/sdks/flutter" && git apply "$OLDPWD/.github/patches/flutter_3.24.4_dropdown_menu_enableFilter.diff")
```

### 1.5 初始化 vcpkg 并编译 Android `arm64-v8a` C/C++ 依赖

```bash
export VCPKG_ROOT="$HOME/vcpkg"
git clone https://github.com/microsoft/vcpkg.git "$VCPKG_ROOT"
(cd "$VCPKG_ROOT" && git checkout 9e593bb18ea69cc5095e012465dcd675a822ed0d && ./bootstrap-vcpkg.sh)

# 在仓库根目录执行（首次编译约需 10–20 分钟，后续复用缓存）
./flutter/build_android_deps.sh arm64-v8a
```

### 1.6 准备 bridge 文件与 Flutter 依赖

```bash
# 确保已按 0.4 节放入 bridge-artifact（Flutter 3.24.5 版本）
(cd flutter && flutter pub get --enforce-lockfile)
```

### 1.7 配置 APK 签名（确保小米平板等真机可直接安装）

Android 系统（尤其是小米 HyperOS / MIUI）拒绝安装未签名 APK。二选一：

- **方案 A（推荐长期使用，支持覆盖升级无需卸载）**：生成个人本地 keystore 并配置 `flutter/android/key.properties`（注意**不要把 keystore 或 `key.properties` 提交到 git**）：

```bash
mkdir -p "$HOME/.rustdesk-keys"
keytool -genkey -v \
  -keystore "$HOME/.rustdesk-keys/rustdesk-release.jks" \
  -keyalg RSA -keysize 2048 -validity 10000 \
  -alias rustdesk

cat > flutter/android/key.properties <<EOF
storePassword=<YOUR_STORE_PASSWORD>
keyPassword=<YOUR_KEY_PASSWORD>
keyAlias=rustdesk
storeFile=$HOME/.rustdesk-keys/rustdesk-release.jks
EOF
```

- **方案 B（快速临时测试）**：沿用 CI 里的 debug 签名（Gradle 自动生成 `~/.android/debug.keystore`，可直接安装）：

```bash
sed -i 's/signingConfigs.release/signingConfigs.debug/g' ./flutter/android/app/build.gradle
```

### 1.8 编译 Full 与 Controller-Only 两个变体

先在当前终端注入自建服务器占位环境变量（如需默认官方服务器则跳过这 3 行）：

```bash
export RUSTDESK_RENDEZVOUS_SERVER="rd.example.com"
export RUSTDESK_RELAY_SERVER=""                        # 留空则复用前者
export RUSTDESK_RS_PUB_KEY="<YOUR_HBBS_PUBLIC_KEY>"

# 调大 Gradle 堆内存，避免打包 OOM
sed -i 's/org.gradle.jvmargs=-Xmx1024M/org.gradle.jvmargs=-Xmx2g/g' ./flutter/android/gradle.properties
```

#### 构建 **Controller-only（纯控制端）** APK

```bash
export RUSTDESK_CONTROLLER_ONLY=1

./flutter/ndk_arm64.sh
mkdir -p ./flutter/android/app/src/main/jniLibs/arm64-v8a
cp ./target/aarch64-linux-android/release/liblibrustdesk.so \
   ./flutter/android/app/src/main/jniLibs/arm64-v8a/librustdesk.so
cp "${ANDROID_NDK_HOME}/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/lib/aarch64-linux-android/libc++_shared.so" \
   ./flutter/android/app/src/main/jniLibs/arm64-v8a/

(cd flutter && flutter build apk --release --target-platform android-arm64 --split-per-abi)
mkdir -p dist
cp flutter/build/app/outputs/flutter-apk/app-arm64-v8a-release.apk \
   dist/rustdesk-1.5.5-android-arm64-controller.apk
```

#### 构建 **Full（综合端）** APK

```bash
unset RUSTDESK_CONTROLLER_ONLY

./flutter/ndk_arm64.sh
cp ./target/aarch64-linux-android/release/liblibrustdesk.so \
   ./flutter/android/app/src/main/jniLibs/arm64-v8a/librustdesk.so
cp "${ANDROID_NDK_HOME}/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/lib/aarch64-linux-android/libc++_shared.so" \
   ./flutter/android/app/src/main/jniLibs/arm64-v8a/

(cd flutter && flutter build apk --release --target-platform android-arm64 --split-per-abi)
mkdir -p dist
cp flutter/build/app/outputs/flutter-apk/app-arm64-v8a-release.apk \
   dist/rustdesk-1.5.5-android-arm64-full.apk
```

### 1.9 校验签名与产物路径

```bash
"$ANDROID_HOME/build-tools/36.0.0/apksigner" verify --verbose \
  dist/rustdesk-1.5.5-android-arm64-controller.apk

# 产物路径：
#   dist/rustdesk-1.5.5-android-arm64-controller.apk
#   dist/rustdesk-1.5.5-android-arm64-full.apk
#
# 快速拷贝到 Windows 桌面方便传给小米平板（替换为你的 Windows 用户名）：
#   cp dist/rustdesk-1.5.5-android-arm64-*.apk /mnt/c/Users/<WinUser>/Desktop/
```

> 编完若用过 `sed` 修改 `build.gradle` 或 `gradle.properties`，建议 `git checkout -- flutter/android/app/build.gradle flutter/android/gradle.properties` 保持工作区干净。

---

## 2. Linux 桌面端（`x86_64`，在 WSL2 Ubuntu 编译）

在 Windows 11 的 WSL2（内置 WSLg）上编译 Linux 桌面端，不仅可以产出完整的 Linux `.deb` / 绿色运行包，还是**本地验证桌面端 Flutter UI 改动最快的方式**（毫秒级热重载）。

### 2.1 安装系统依赖

```bash
sudo apt-get update
sudo apt-get install -y \
  build-essential clang cmake curl gcc g++ git \
  libayatana-appindicator3-dev libasound2-dev libclang-dev \
  libgstreamer1.0-dev libgstreamer-plugins-base1.0-dev \
  libgtk-3-dev libpulse-dev libssl-dev libva-dev \
  libxcb-randr0-dev libxcb-shape0-dev libxcb-xfixes0-dev \
  libxdo-dev libxfixes-dev llvm-dev nasm ninja-build \
  pkg-config python3 unzip wget xz-utils \
  libwayland-dev wayland-protocols

# 避免与 vcpkg 编译的 libopus 冲突（与 CI 一致）
sudo apt-get remove -y libopus-dev || true

# 如需打包支持 DRM 捕获的 .deb（不加 --no-drm 时）再额外安装：
# sudo apt-get install -y meson libdrm-dev libegl1-mesa-dev libgles2-mesa-dev
```

### 2.2 工具链与 vcpkg（复用第 1 节已装环境）

确认以下工具就绪（若第 1 节已安装可直接复用）：
- Rust `1.75`（`x86_64-unknown-linux-gnu`）
- Flutter `3.24.5`（已打 `flutter_3.24.4_dropdown_menu_enableFilter.diff`）
- Bridge 文件：`bridge-artifact`（见 0.4 节）
- vcpkg `9e593bb18ea69cc5095e012465dcd675a822ed0d`，安装 Linux `x64-linux` 依赖：

```bash
export VCPKG_ROOT="$HOME/vcpkg"
"$VCPKG_ROOT/vcpkg" install --triplet x64-linux --x-install-root="$VCPKG_ROOT/installed"
(cd flutter && flutter pub get --enforce-lockfile)
```

### 2.3 编译 Full 与 Controller-Only 两个变体

先注入可选的自建服务器环境变量：

```bash
export RUSTDESK_RENDEZVOUS_SERVER="rd.example.com"
export RUSTDESK_RELAY_SERVER=""
export RUSTDESK_RS_PUB_KEY="<YOUR_HBBS_PUBLIC_KEY>"
```

#### 方式 A：构建绿色可运行 Bundle（推荐本地测试，无需打包 `.deb`）

```bash
# 1) Controller-only 变体
export RUSTDESK_CONTROLLER_ONLY=1
cargo build --locked --release --lib --features flutter,hwcodec,unix-file-copy-paste
(cd flutter && flutter build linux --release)
# 直接运行（WSLg 自动弹窗）：
./flutter/build/linux/x64/release/bundle/rustdesk

# 2) Full 变体
unset RUSTDESK_CONTROLLER_ONLY
cargo build --locked --release --lib --features flutter,hwcodec,unix-file-copy-paste
(cd flutter && flutter build linux --release)
./flutter/build/linux/x64/release/bundle/rustdesk
```

#### 方式 B：打包 `.deb` 安装包（通过 `build.py`）

```bash
# Controller-only（加 --no-drm 跳过 libdrmtap，WSL2 下最快最稳）
export RUSTDESK_CONTROLLER_ONLY=1
./build.py --flutter --hwcodec --unix-file-copy-paste --no-drm
mv rustdesk-1.5.5.deb dist/rustdesk-1.5.5-linux-x86_64-controller.deb

# Full
unset RUSTDESK_CONTROLLER_ONLY
./build.py --flutter --hwcodec --unix-file-copy-paste --no-drm
mv rustdesk-1.5.5.deb dist/rustdesk-1.5.5-linux-x86_64-full.deb
```

**产物路径**：
- 绿色运行目录：`flutter/build/linux/x64/release/bundle/`（可执行文件 `rustdesk` + `lib/librustdesk.so`）
- `.deb` 安装包：`dist/rustdesk-1.5.5-linux-x86_64-{full,controller}.deb`

### 2.4 借 WSLg 秒速验证 Flutter UI 改动（热重载技巧）

桌面端 Linux / Windows / macOS 共用同一套 `flutter/lib/desktop/` UI 代码。一旦编译好一次 `target/release/liblibrustdesk.so`，之后仅修改 Dart UI 时**完全不用重编 Rust**：

```bash
# 技巧：flutter run（Debug 模式）默认找 target/debug/liblibrustdesk.so，
# 直接软链已编好的 release 动态库，省去 Debug 版 Rust 编译时间：
mkdir -p target/debug
ln -sf ../release/liblibrustdesk.so target/debug/liblibrustdesk.so

cd flutter
flutter run -d linux
# 启动后终端按 r 热重载、按 R 热重启，实时预览所有主界面 / 弹窗 / 工具栏 UI 改动！
```

---

## 3. Windows 桌面端（`x86_64`，在 Windows 宿主机编译）

### 3.1 为什么不建议在 WSL2 内交叉编译 Windows MSVC？

虽然理论上可用 `cargo-xwin` 交叉编译纯 Rust 代码，但 RustDesk Windows 版无法在 WSL2 内完整构建：
1. **vcpkg 静态库链**：`x64-windows-static` 依赖原生 MSVC `cl.exe` / `link.exe` / Windows SDK 头文件，WSL2 下难以跑通 `ffmpeg`/`libvpx`/`aom` 等全套多媒体构建；
2. **原生 C++ / 资源 / 辅助 DLL**：`build.rs` 编译 `src/platform/windows.cc` 与 `res/manifest.xml`（`winres`），且 `RustDeskTempTopMostWindow` 必须通过 `MSBuild` 编译 `WindowInjection.dll`；
3. **Flutter Windows Runner**：`flutter build windows` 必须调用 Windows 宿主机的 CMake + Visual Studio 生成器构建 Win32 原生宿主与 ANGLE 渲染层。

因此在 WSL 所在的 **Windows 宿主机 PowerShell** 直接原生编译最快也最稳。

### 3.2 宿主机依赖安装（与 `.github/workflows/desktop-release.yml` 一致）

1. **Visual Studio 2022 Build Tools**（或 Visual Studio 2022 Community）：
   - 安装时勾选 **「使用 C++ 的桌面开发」**，并确认包含 **Windows 10/11 SDK**、**MSVC v143 生成工具** 与 **用于 Windows 的 C++ CMake 工具**。
2. **Git for Windows**（含 Git Bash，后续 `git apply` 会用到）、**Python 3**（勾选 Add to PATH）。
3. **LLVM / Clang `15.0.6`**（`bindgen` 需要）：
   - 从 [LLVM 15.0.6 Release](https://github.com/llvm/llvm-project/releases/tag/llvmorg-15.0.6) 下载 `LLVM-15.0.6-win64.exe` 安装（默认路径 `C:\Program Files\LLVM`），设置环境变量 `LIBCLANG_PATH=C:\Program Files\LLVM\bin`。
4. **Rust `1.75` (`x86_64-pc-windows-msvc`)**：
   ```powershell
   # 安装 rustup-init.exe 后在 PowerShell 执行：
   rustup toolchain install 1.75.0-x86_64-pc-windows-msvc
   rustup default 1.75.0-x86_64-pc-windows-msvc
   rustup component add rustfmt
   ```
5. **Flutter `3.24.5` + RustDesk 定制 Windows 引擎 + 下拉补丁**：
   - 下载 [flutter_windows_3.24.5-stable.zip](https://storage.googleapis.com/flutter_infra_release/releases/stable/windows/flutter_windows_3.24.5-stable.zip) 解压到 `C:\src\flutter`，将 `C:\src\flutter\bin` 加入 `PATH`。
   - 在 PowerShell 中替换 RustDesk 定制的 `windows-x64-release` 引擎（修复 Flutter 3.24 Windows 输入法/多窗口问题）并应用补丁：
   ```powershell
   flutter precache --windows

   Invoke-WebRequest -Uri https://github.com/rustdesk/engine/releases/download/main/windows-x64-release.zip -OutFile windows-x64-release.zip
   if ((Get-FileHash windows-x64-release.zip -Algorithm SHA256).Hash -ne 'ec8cabf36ee4ff24c8d98de25b00e70781eb03876265aee84d0fe554a110036e') {
       throw 'windows-x64-release.zip: SHA-256 mismatch'
   }
   Expand-Archive -Path windows-x64-release.zip -DestinationPath windows-x64-release -Force
   Move-Item -Force windows-x64-release\* C:\src\flutter\bin\cache\artifacts\engine\windows-x64-release\
   Remove-Item -Recurse -Force windows-x64-release, windows-x64-release.zip

   # 应用下拉菜单补丁（在 RustDesk 仓库根目录执行）
   Copy-Item .github\patches\flutter_3.24.4_dropdown_menu_enableFilter.diff C:\src\flutter\
   Push-Location C:\src\flutter
   git apply flutter_3.24.4_dropdown_menu_enableFilter.diff
   Pop-Location
   ```
6. **vcpkg（`C:\vcpkg`，锁定提交 `9e593bb18ea69cc5095e012465dcd675a822ed0d`）**：
   ```powershell
   git clone https://github.com/microsoft/vcpkg.git C:\vcpkg
   Push-Location C:\vcpkg
   git checkout 9e593bb18ea69cc5095e012465dcd675a822ed0d
   .\bootstrap-vcpkg.bat
   Pop-Location

   $env:VCPKG_ROOT = "C:\vcpkg"
   $env:VCPKG_DEFAULT_HOST_TRIPLET = "x64-windows-static"
   # 在 RustDesk 仓库根目录执行（读取 vcpkg.json）：
   C:\vcpkg\vcpkg.exe install --triplet x64-windows-static --x-install-root="C:\vcpkg\installed"
   ```
7. **编译 `RustDeskTempTopMostWindow`（`WindowInjection.dll`，隐私模式/临时置顶依赖）**：
   在 **Developer PowerShell for VS 2022** 中执行：
   ```powershell
   git clone https://github.com/rustdesk-org/RustDeskTempTopMostWindow.git C:\src\RustDeskTempTopMostWindow
   Push-Location C:\src\RustDeskTempTopMostWindow
   git checkout ecd8d6a139eee76845ea66423fb739af450fda90
   msbuild WindowInjection\WindowInjection.vcxproj -p:Configuration=Release -p:Platform=x64 /p:TargetVersion=Windows10
   Pop-Location
   # 产出路径：C:\src\RustDeskTempTopMostWindow\WindowInjection\x64\Release\WindowInjection.dll
   ```
8. **准备 Bridge 文件与 Flutter 依赖**（在仓库根目录）：
   ```powershell
   # 按 0.4 节放入 bridge-artifact（Flutter 3.24.5）
   Push-Location flutter
   flutter pub get --enforce-lockfile
   Pop-Location
   ```

### 3.3 编译 Full 与 Controller-Only 两个变体（PowerShell）

打开 **Developer PowerShell for VS 2022**，进入仓库根目录并设置环境：

```powershell
$env:VCPKG_ROOT = "C:\vcpkg"
$env:LIBCLANG_PATH = "C:\Program Files\LLVM\bin"

# 可选：注入自建默认服务器（纯占位符，不要提交到仓库）
$env:RUSTDESK_RENDEZVOUS_SERVER = "rd.example.com"
$env:RUSTDESK_RELAY_SERVER = ""
$env:RUSTDESK_RS_PUB_KEY = "<YOUR_HBBS_PUBLIC_KEY>"
```

#### 构建 **Full（综合端）** 或 **Controller-only（纯控制端）**

```powershell
# === 选择变体（二选一）===
# 1) Full 综合端：
$VARIANT = "full"
Remove-Item Env:RUSTDESK_CONTROLLER_ONLY -ErrorAction SilentlyContinue

# 2) Controller-only 纯控制端（需要编纯控制端时取消下面两行注释）：
# $VARIANT = "controller"
# $env:RUSTDESK_CONTROLLER_ONLY = "1"

# 编译 Rust 核心 + Flutter Release（--vram 启用硬件显存编码）
python .\build.py --portable --flutter --skip-portable-pack --hwcodec --vram

# 整理便携目录 ./rustdesk
Remove-Item -Recurse -Force .\rustdesk -ErrorAction SilentlyContinue
Move-Item .\flutter\build\windows\x64\runner\Release .\rustdesk
Copy-Item C:\src\RustDeskTempTopMostWindow\WindowInjection\x64\Release\WindowInjection.dll .\rustdesk\

# 复制 Runner.res（保留单文件 exe 的应用图标与版本信息）
$runnerRes = Get-ChildItem -Recurse -Filter "Runner.res" | Select-Object -First 1
if ($runnerRes) {
    Copy-Item $runnerRes.FullName .\libs\portable\Runner.res -Force
}

# 可选：打包为单文件自解压 .exe（与 desktop-release.yml 一致）
(Get-Content res\manifest.xml) | Where-Object { $_ -notmatch 'dpiAware' } | Set-Content res\manifest.xml
Push-Location .\libs\portable
pip install -r requirements.txt
python .\generate.py -f ..\..\rustdesk\ -o . -e ..\..\rustdesk\rustdesk.exe
Pop-Location

New-Item -ItemType Directory -Force .\dist | Out-Null
Move-Item -Force .\target\release\rustdesk-portable-packer.exe ".\dist\rustdesk-1.5.5-windows-x86_64-$VARIANT.exe"
git checkout -- res\manifest.xml
```

**产物路径**：
- 便携解压目录（可直接双击测试）：`.\rustdesk\rustdesk.exe`
- 单文件自解压可执行文件：`.\dist\rustdesk-1.5.5-windows-x86_64-full.exe` 与 `.\dist\rustdesk-1.5.5-windows-x86_64-controller.exe`

---

## 4. macOS 桌面端（`aarch64`，在本机 Mac 终端编译）

> **平台要求**：macOS 产物依赖 Apple Xcode、Metal、ScreenCaptureKit、CocoaPods、`codesign` 与 `create-dmg`，**必须在真 Mac（Apple Silicon）上编译**，WSL2 / Windows 无法交叉构建。
>
> **轻量化替代方案**：如果你的日常 Mac（例如使用 Nix / `nix-darwin`）不想安装 Flutter、vcpkg、NASM 2.16 等重型构建链，可以直接在 GitHub 网页或终端触发仓库内置的云端工作流 **`Build Minimal Desktop (macOS & Windows)`**（`.github/workflows/desktop-release.yml`），它会自动读取 Repository Secrets、完成 ad-hoc 自签名并输出 `.dmg`。

以下步骤严格对齐 `.github/workflows/desktop-release.yml`：

### 4.1 安装 Xcode 与基础命令行依赖

```bash
# 1) 安装 Xcode（App Store）并启用 Command Line Tools + CocoaPods
xcode-select --install || true
sudo xcodebuild -license accept
gem list cocoapods -i || sudo gem install cocoapods

# 2) Homebrew 工具（create-dmg、pkg-config、gnu-sed）
brew install create-dmg pkg-config gnu-sed

# 3) 安装官方 NASM 2.16.03（严禁使用 brew install nasm！Homebrew 默认装 NASM 3.x 会导致 aom 汇编失败）
wget -O /tmp/nasm-2.16.03-macosx.zip \
  https://www.nasm.us/pub/nasm/releasebuilds/2.16.03/macosx/nasm-2.16.03-macosx.zip
echo "0d29bcd8a5fc617333f4549c7c1f93d1866a4a0915c40359e0a8585bb1a5aa75  /tmp/nasm-2.16.03-macosx.zip" | shasum -a 256 -c -
unzip -q /tmp/nasm-2.16.03-macosx.zip -d /tmp
sudo cp /tmp/nasm-2.16.03/nasm /usr/local/bin/nasm
rm -rf /tmp/nasm-2.16.03 /tmp/nasm-2.16.03-macosx.zip
nasm --version
```

### 4.2 安装 Rust `1.81` 与 Flutter `3.44.9`

```bash
# Rust 1.81（cidre 要求 >= 1.81）
rustup toolchain install 1.81.0 --target aarch64-apple-darwin
rustup override set 1.81.0
rustup component add rustfmt

# Flutter 3.44.9（Apple Silicon arm64）
mkdir -p "$HOME/sdks"
wget -O /tmp/flutter_macos_arm64_3.44.9.zip \
  https://storage.googleapis.com/flutter_infra_release/releases/stable/macos/flutter_macos_arm64_3.44.9-stable.zip
unzip -q /tmp/flutter_macos_arm64_3.44.9.zip -d "$HOME/sdks"
rm -f /tmp/flutter_macos_arm64_3.44.9.zip

export PATH="$HOME/sdks/flutter/bin:$PATH"

# Flutter 3.44 默认开启 SwiftPM，本仓库插件仍使用 CocoaPods，必须关闭
flutter config --no-enable-swift-package-manager

# 修复 Flutter macOS 调度器挂起问题（flutter/flutter#133533）
sed -i '' -e 's/_setFramesEnabledState(false);/\/\/_setFramesEnabledState(false);/g' \
  "$HOME/sdks/flutter/packages/flutter/lib/src/scheduler/binding.dart"
```

### 4.3 应用 Flutter 3.44 临时源码补丁、准备 Bridge 与 vcpkg

```bash
# 1) 用 GNU sed 运行 Flutter 3.44 补丁脚本（macOS 自带 BSD sed 不兼容 sed -i 无后缀）
#    注意：该脚本会就地修改少量源码与 flutter/pubspec.lock，编完请用 git checkout -- . 还原，不要提交！
export PATH="$(brew --prefix gnu-sed)/libexec/gnubin:$PATH"
bash .github/patches/apply_flutter_3.44_source_patches.sh

# 2) 按 0.4 节放入 Flutter 3.44 对应的 bridge-artifact-flutter-3.44
#    （如修改了 src/flutter_ffi.rs，则在此处运行 flutter_rust_bridge_codegen）
(cd flutter && flutter pub get --enforce-lockfile)

# 3) 初始化 vcpkg 并安装 arm64-osx 依赖
export VCPKG_ROOT="$HOME/vcpkg"
git clone https://github.com/microsoft/vcpkg.git "$VCPKG_ROOT"
(cd "$VCPKG_ROOT" && git checkout 9e593bb18ea69cc5095e012465dcd675a822ed0d && ./bootstrap-vcpkg.sh)
"$VCPKG_ROOT/vcpkg" install --triplet arm64-osx --x-install-root="$VCPKG_ROOT/installed"
```

### 4.4 编译 Full 与 Controller-Only 两个变体

```bash
# 对齐 macOS arm64 最低部署版本 12.3（ScreenCaptureKit 要求）
MIN_MACOS_VERSION="12.3"
sed -i -e "s/MACOSX_DEPLOYMENT_TARGET\=[0-9]*.[0-9]*/MACOSX_DEPLOYMENT_TARGET=${MIN_MACOS_VERSION}/" build.py
sed -i -e "s/platform :osx, '.*'/platform :osx, '${MIN_MACOS_VERSION}'/" flutter/macos/Podfile
sed -i -e "s/osx_minimum_system_version = \"[0-9]*.[0-9]*\"/osx_minimum_system_version = \"${MIN_MACOS_VERSION}\"/" Cargo.toml
sed -i -e "s/MACOSX_DEPLOYMENT_TARGET = [0-9]*.[0-9]*;/MACOSX_DEPLOYMENT_TARGET = ${MIN_MACOS_VERSION};/" flutter/macos/Runner.xcodeproj/project.pbxproj
export MACOSX_DEPLOYMENT_TARGET="${MIN_MACOS_VERSION}"

# 可选：注入自建默认服务器（纯占位符，切勿写入任何提交文件）
export RUSTDESK_RENDEZVOUS_SERVER="rd.example.com"
export RUSTDESK_RELAY_SERVER=""
export RUSTDESK_RS_PUB_KEY="<YOUR_HBBS_PUBLIC_KEY>"

mkdir -p dist
APP_PATH="./flutter/build/macos/Build/Products/Release/RustDesk.app"
```

#### 构建 **Full（综合端）** + Ad-hoc 自签名 + 打 DMG

```bash
unset RUSTDESK_CONTROLLER_ONLY

./build.py --flutter --hwcodec --unix-file-copy-paste --screencapturekit

# 清理扩展属性、ad-hoc 自签名并严格校验完整性
xattr -cr "$APP_PATH"
codesign --force --deep --sign - "$APP_PATH"
codesign --verify --deep --strict --verbose=2 "$APP_PATH"

# 打包 DMG
rm -f dist/rustdesk-1.5.5-macos-aarch64-full.dmg
create-dmg \
  --icon "RustDesk.app" 200 190 \
  --hide-extension "RustDesk.app" \
  --window-size 800 400 \
  --app-drop-link 600 185 \
  "dist/rustdesk-1.5.5-macos-aarch64-full.dmg" \
  "$APP_PATH"
```

#### 构建 **Controller-only（纯控制端）** + Ad-hoc 自签名 + 打 DMG

```bash
export RUSTDESK_CONTROLLER_ONLY=1

./build.py --flutter --hwcodec --unix-file-copy-paste --screencapturekit

xattr -cr "$APP_PATH"
codesign --force --deep --sign - "$APP_PATH"
codesign --verify --deep --strict --verbose=2 "$APP_PATH"

rm -f dist/rustdesk-1.5.5-macos-aarch64-controller.dmg
create-dmg \
  --icon "RustDesk.app" 200 190 \
  --hide-extension "RustDesk.app" \
  --window-size 800 400 \
  --app-drop-link 600 185 \
  "dist/rustdesk-1.5.5-macos-aarch64-controller.dmg" \
  "$APP_PATH"
```

**产物路径**：
- 应用包：`./flutter/build/macos/Build/Products/Release/RustDesk.app`
- 安装镜像：`dist/rustdesk-1.5.5-macos-aarch64-full.dmg` 与 `dist/rustdesk-1.5.5-macos-aarch64-controller.dmg`

> **编译后还原工作区**：由于 `apply_flutter_3.44_source_patches.sh` 与 `MIN_MACOS_VERSION` 临时修改了仓库文件，打包完成后请执行 `git checkout -- .` 清理本地改动，避免误提交 Flutter 3.44 临时补丁破坏其他平台的 3.24.5 构建。

---

## 5. 常见排查速查

| 现象 | 原因与解决办法 |
| :--- | :--- |
| `flutter pub get --enforce-lockfile` 失败 | Flutter SDK 版本不匹配：Android / Linux / Windows x64 必须用 `3.24.5`；macOS arm64 必须用 `3.44.9` 且先执行 `apply_flutter_3.44_source_patches.sh`。 |
| 编译提示缺少 `bridge_generated.rs` 或 `generated_bridge.dart` | 未放置 bridge 生成文件，按 **0.4 节**用 `gh run download` 下载对应版本的 bridge 产物即可。 |
| 切换 `full` / `controller-only` 或修改服务器环境变量后未生效 | 确认环境变量已 `export`（PowerShell 用 `$env:...`）；如仍缓存可先 `rm -f target/release/liblibrustdesk.*` 再重编。 |
| 小米平板提示「解析软件包失败 / 未签名」 | 确认未遗漏 1.7 节签名配置，并用 `apksigner verify --verbose` 校验输出 `Verifies`。 |
| macOS 首次打开提示「已损坏」或无法验证开发者 | 本机自签或下载的 ad-hoc 包首次打开可能带隔离属性，执行 `xattr -cr /Applications/RustDesk.app` 后再打开即可。 |
