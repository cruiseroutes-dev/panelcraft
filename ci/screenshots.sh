#!/bin/bash
# Boots an iPad simulator, launches PanelCraft in demo mode in each editor
# mode, takes screenshots, and collects the app's PNG/JPEG/PDF exports.
set -uo pipefail
UDID="$1"; APP="$2"; OUT="$3"
BUNDLE=com.example.PanelCraft
mkdir -p "$OUT"

xcrun simctl boot "$UDID" 2>/dev/null || true
xcrun simctl bootstatus "$UDID" -b
xcrun simctl ui "$UDID" appearance light || true
xcrun simctl install "$UDID" "$APP"

shot() { # name, launch args...
  local name="$1"; shift
  xcrun simctl terminate "$UDID" "$BUNDLE" 2>/dev/null || true
  xcrun simctl launch --console-pty "$UDID" "$BUNDLE" -PanelCraftDemo YES "$@" > "$OUT/$name.log" 2>&1 &
  local pid=$!
  sleep 14
  xcrun simctl io "$UDID" screenshot "$OUT/$name.png"
  kill $pid 2>/dev/null || true
}

shot 1-home     -PanelCraftDemoOpen NO
shot 2-draw     -PanelCraftDemoMode draw
shot 3-panels   -PanelCraftDemoMode panels
shot 4-bubbles  -PanelCraftDemoMode bubbles
shot 5-zoomed   -PanelCraftDemoMode draw -PanelCraftDemoZoom 6
shot 6-fill     -PanelCraftDemoMode draw -PanelCraftDemoFill YES

DATA=$(xcrun simctl get_app_container "$UDID" "$BUNDLE" data)
cp -R "$DATA/Documents/DemoExports" "$OUT/exports" 2>/dev/null || echo "No exports found"
ls -la "$OUT" "$OUT/exports" || true
