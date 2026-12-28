#!/usr/bin/env bash
# 在 Linux x64（Ubuntu/Debian）下构建 CryptDrop Linux 桌面包
# 依赖：flutter、clang、cmake、ninja-build、pkg-config、libgtk-3-dev、libblkid-dev、liblzma-dev
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

if [ "$(uname -s)" != "Linux" ]; then
  echo "[X] 该脚本只能在 Linux 上运行（当前系统：$(uname -s)）。Flutter Linux 桌面端不支持交叉编译。" >&2
  echo "    请在 Ubuntu/Debian 上执行；macOS 上请用 build_ios.sh。" >&2
  exit 1
fi

missing=()
for tool in flutter clang cmake ninja pkg-config tar; do
  command -v "$tool" >/dev/null 2>&1 || missing+=("$tool")
done
if [ "${#missing[@]}" -gt 0 ]; then
  echo "[X] 缺少构建工具：${missing[*]}" >&2
  echo "    Ubuntu/Debian 可执行：" >&2
  echo "    sudo apt-get install -y clang cmake ninja-build pkg-config libgtk-3-dev libblkid-dev liblzma-dev" >&2
  exit 1
fi
if ! pkg-config --exists gtk+-3.0; then
  echo "[X] 未找到 GTK3 开发包，请执行：sudo apt-get install -y libgtk-3-dev" >&2
  exit 1
fi

cd "$ROOT/CryptDrop"
VERSION="$(sed -n 's/^version: *\([0-9.]*\).*/\1/p' pubspec.yaml)"

flutter pub get
flutter build linux --release

OUTDIR="$ROOT/release/CryptDrop-$VERSION"
mkdir -p "$OUTDIR"
OUT="$OUTDIR/CryptDrop-Linux-x64.tar.gz"
rm -f "$OUT"
tar -czf "$OUT" -C build/linux/x64/release/bundle .
echo "[OK] $OUT"

# .deb 安装包（Ubuntu/Debian：sudo apt install ./cryptdrop_<ver>_amd64.deb）
if command -v dpkg-deb >/dev/null 2>&1; then
  PKG="$OUTDIR/cryptdrop_${VERSION}_amd64"
  rm -rf "$PKG"
  mkdir -p "$PKG/DEBIAN" "$PKG/opt/cryptdrop" "$PKG/usr/bin" \
           "$PKG/usr/share/applications" "$PKG/usr/share/icons/hicolor/256x256/apps"
  cp -r build/linux/x64/release/bundle/. "$PKG/opt/cryptdrop/"
  ln -sf /opt/cryptdrop/cryptdrop "$PKG/usr/bin/cryptdrop"
  cp linux/runner/resources/app_icon.png "$PKG/usr/share/icons/hicolor/256x256/apps/cryptdrop.png"
  cat > "$PKG/usr/share/applications/cryptdrop.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=CryptDrop
Comment=End-to-end encrypted P2P file transfer
Exec=/opt/cryptdrop/cryptdrop %U
Icon=cryptdrop
Categories=Network;Utility;
Terminal=false
EOF
  INSTALLED_SIZE="$(du -sk "$PKG" | cut -f1)"
  cat > "$PKG/DEBIAN/control" <<EOF
Package: cryptdrop
Version: ${VERSION}
Section: net
Priority: optional
Architecture: amd64
Installed-Size: ${INSTALLED_SIZE}
Depends: libgtk-3-0 | libgtk-3-0t64, libblkid1, liblzma5, libstdc++6
Maintainer: CryptDrop <noreply@users.noreply.github.com>
Description: End-to-end encrypted P2P file transfer
 CryptDrop transfers files directly between devices with X25519 key
 agreement, AES-256-GCM encryption and UDP hole punching, falling back
 to an encrypted relay that never sees keys or plaintext.
EOF
  if dpkg-deb -Zxz --build --root-owner-group "$PKG" "$OUTDIR/cryptdrop_${VERSION}_amd64.deb" >/dev/null 2>&1; then
    echo "[OK] $OUTDIR/cryptdrop_${VERSION}_amd64.deb"
  else
    echo "[!] .deb 打包失败（不影响 tar.gz）"
  fi
  rm -rf "$PKG"
else
  echo "[i] 未找到 dpkg-deb，跳过 .deb 安装包"
fi

# 可选：安装 appimagetool 后生成 AppImage
#   wget -O /usr/local/bin/appimagetool https://github.com/AppImage/AppImageKit/releases/download/continuous/appimagetool-x86_64.AppImage
#   chmod +x /usr/local/bin/appimagetool
if command -v appimagetool >/dev/null 2>&1; then
  APPDIR="$(mktemp -d)"
  cp -r build/linux/x64/release/bundle/. "$APPDIR/"
  cp linux/runner/resources/app_icon.png "$APPDIR/cryptdrop.png"
  cat > "$APPDIR/cryptdrop.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=CryptDrop
Comment=End-to-end encrypted P2P file transfer
Exec=cryptdrop
Icon=cryptdrop
Categories=Network;Utility;
Terminal=false
EOF
  cat > "$APPDIR/AppRun" <<'EOF'
#!/bin/sh
HERE="$(dirname "$(readlink -f "$0")")"
exec "$HERE/cryptdrop" "$@"
EOF
  chmod +x "$APPDIR/AppRun"
  if appimagetool "$APPDIR" "$OUTDIR/CryptDrop-Linux-x64.AppImage" >/dev/null 2>&1; then
    echo "[OK] $OUTDIR/CryptDrop-Linux-x64.AppImage"
  else
    echo "[!] AppImage 生成失败（不影响 tar.gz），可直接使用 tar.gz：解压后运行 ./cryptdrop"
  fi
  rm -rf "$APPDIR"
else
  echo "[i] 未安装 appimagetool，跳过 AppImage；tar.gz 已可用：解压后运行 ./cryptdrop"
fi
echo "[i] 构建版本：$VERSION"
