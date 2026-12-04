#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BIN_DIR="${HOME}/.local/bin"
OPT_DIR="${HOME}/.local/share/quickgui-pro"
APP_DIR="${HOME}/.local/share/applications"

mkdir -p "${BIN_DIR}" "${OPT_DIR}" "${APP_DIR}" "${HOME}/vm"

echo "[1/4] Installing quickemu multi-backend scripts..."
cp -a "${ROOT_DIR}/quickemu" "${OPT_DIR}/"
chmod +x "${OPT_DIR}/quickemu/quickemu" "${OPT_DIR}/quickemu/quickget" "${OPT_DIR}/quickemu/quickemu-pro-lib.sh"
ln -sf "${OPT_DIR}/quickemu/quickemu" "${BIN_DIR}/quickemu"
ln -sf "${OPT_DIR}/quickemu/quickget" "${BIN_DIR}/quickget"

echo "[2/4] Installing host-ctl bridge tools..."
for tool in mac-vm-ctl mac-desktop ego-desktop ohos-ctl android-vm android-ctl vm-snapshot vm-bridge win-qmp vm-clip vm-batch; do
  if [ -f "${ROOT_DIR}/host-ctl/${tool}" ]; then
    cp -a "${ROOT_DIR}/host-ctl/${tool}" "${BIN_DIR}/${tool}"
    chmod +x "${BIN_DIR}/${tool}"
  fi
done

echo "[3/4] Installing Quickgui Pro application..."
if [ -d "${ROOT_DIR}/bundle" ] && [ -x "${ROOT_DIR}/bundle/quickgui" ]; then
  rm -rf "${OPT_DIR}/bundle"
  cp -a "${ROOT_DIR}/bundle" "${OPT_DIR}/bundle"
elif command -v flutter >/dev/null 2>&1; then
  (
    cd "${ROOT_DIR}/quickgui"
    flutter config --enable-linux-desktop >/dev/null 2>&1 || true
    flutter pub get
    flutter build linux --release
  )
  rm -rf "${OPT_DIR}/bundle"
  cp -a "${ROOT_DIR}/quickgui/build/linux/x64/release/bundle" "${OPT_DIR}/bundle"
else
  echo "ERROR: No prebuilt bundle/ found and 'flutter' is not in PATH."
  echo "Install Flutter 3.22+ or download the prebuilt release tarball."
  exit 1
fi

cat > "${BIN_DIR}/quickgui" <<EOF
#!/usr/bin/env bash
export PATH="\$HOME/.local/bin:\$HOME/.cargo/bin:\$PATH"
exec "${OPT_DIR}/bundle/quickgui" "\$@"
EOF
chmod +x "${BIN_DIR}/quickgui"

echo "[4/4] Installing desktop entry..."
ICON_PATH="${ROOT_DIR}/quickgui/assets/images/logo_pink.png"
if [ -f "${ICON_PATH}" ]; then
  cp -a "${ICON_PATH}" "${OPT_DIR}/quickgui-pro.png"
fi

cat > "${APP_DIR}/quickgui.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=Quickgui 虚拟机中心
GenericName=Virtual Machine Manager
Comment=统一管理 Windows / macOS / OpenHarmony / Linux 虚拟机
Exec=${BIN_DIR}/quickgui
Icon=${OPT_DIR}/quickgui-pro.png
Terminal=false
Categories=System;Emulator;
Keywords=VM;QEMU;Quickemu;macOS;Windows;OpenHarmony;
StartupNotify=true
EOF
update-desktop-database "${APP_DIR}" 2>/dev/null || true

echo "Done! Run 'quickgui' or launch 'Quickgui 虚拟机中心' from your app menu."
