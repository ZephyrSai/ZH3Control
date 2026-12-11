#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DRIVER_SRC="$ROOT_DIR/ZH3Audio.driver"
HAL_DIR="/Library/Audio/Plug-Ins/HAL"
DRIVER_DST="$HAL_DIR/ZH3Audio.driver"

if [ ! -d "$DRIVER_SRC" ]; then
    "$ROOT_DIR/scripts/build_driver.sh"
fi

echo "Installing ZH3Audio.driver to $HAL_DIR..."
sudo rm -rf "$DRIVER_DST"
sudo cp -R "$DRIVER_SRC" "$DRIVER_DST"
sudo xattr -cr "$DRIVER_DST" || true
sudo chown -R root:wheel "$DRIVER_DST"
sudo chmod -R 755 "$DRIVER_DST"
sudo killall -9 coreaudiod || true
echo "Installed ZH3Audio.driver and restarted coreaudiod."
