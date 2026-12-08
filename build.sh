#!/bin/bash
# ComicPress 빌드 스크립트: Swift 패키지를 빌드해 dist/ComicPress.app 을 만듭니다.
set -euo pipefail
cd "$(dirname "$0")"

# APPSTORE=1 ./build.sh → 앱스토어용: 엄격한 샌드박스, Kindle(kindlegen) 형식 제외
APP=dist/ComicPress.app
LOGDIR="${TMPDIR:-/tmp}"
FLAGS=()
ENTITLEMENTS=Resources/ComicPress.entitlements
if [ "${APPSTORE:-0}" = "1" ]; then
  FLAGS=(-D APPSTORE)
  ENTITLEMENTS=Resources/ComicPress-AppStore.entitlements
  echo "▶ App Store 빌드"
fi
SPM_FLAGS=()
for f in "${FLAGS[@]+"${FLAGS[@]}"}"; do SPM_FLAGS+=(-Xswiftc "$f"); done
echo "▶ swift build (release)"
if swift build -c release "${SPM_FLAGS[@]+"${SPM_FLAGS[@]}"}" 2>"$LOGDIR/comicpress-spm.log"; then
  BIN="$(swift build -c release --show-bin-path)/ComicPress"
else
  # SwiftPM 이 매니페스트를 처리하지 못하는 환경(깨진 Command Line Tools 등)에서는
  # swiftc 로 직접 컴파일합니다. 기본 SDK 가 안 되면 설치된 다른 SDK 를 최신순으로 시도합니다.
  echo "⚠ swift build 실패 → swiftc 로 직접 빌드 (로그: $LOGDIR/comicpress-spm.log)"
  mkdir -p .build/manual
  BIN=.build/manual/ComicPress
  DEFAULT_SDK="$(xcrun --show-sdk-path 2>/dev/null || true)"
  SDKS=("$DEFAULT_SDK")
  for s in $(/bin/ls -d "$(dirname "$DEFAULT_SDK")"/MacOSX[0-9]*.sdk 2>/dev/null | sort -r -V); do
    [ -L "$s" ] || SDKS+=("$s")
  done
  built=0
  for sdk in "${SDKS[@]}"; do
    [ -n "$sdk" ] || continue
    echo "  · SDK: $sdk"
    if swiftc -O -parse-as-library "${FLAGS[@]+"${FLAGS[@]}"}" -sdk "$sdk" -target "$(uname -m)-apple-macos13.0" \
         -module-name ComicPress Sources/ComicPress/*.swift \
         -framework PDFKit -framework CoreImage -framework AppKit -framework CoreML -framework Security -framework Vision \
         -o "$BIN" 2>"$LOGDIR/comicpress-swiftc.log"; then
      built=1; break
    fi
  done
  if [ "$built" != 1 ]; then
    cat "$LOGDIR/comicpress-swiftc.log" >&2
    echo "✗ 빌드 실패" >&2
    exit 1
  fi
fi

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/ComicPress"
cp Resources/Info.plist "$APP/Contents/Info.plist"
# 지원 언어 폴더: 메뉴와 열기/저장 창 같은 시스템 UI가 해당 언어로 표시됩니다.
for l in en ko ja zh-Hans fr es; do mkdir -p "$APP/Contents/Resources/$l.lproj"; done

# AI 확대 모델 (Real-ESRGAN animevideov3, BSD-3). Xcode 가 있으면 미리 컴파일하고,
# 없으면 .mlpackage 를 넣어 두고 앱이 처음 쓸 때 컴파일합니다.
if xcrun --find coremlcompiler >/dev/null 2>&1; then
  xcrun coremlcompiler compile Resources/ComicUpscaler.mlpackage "$APP/Contents/Resources" >/dev/null
else
  cp -R Resources/ComicUpscaler.mlpackage "$APP/Contents/Resources/"
fi
cp Resources/ThirdPartyNotices.txt "$APP/Contents/Resources/ThirdPartyNotices.txt"

# 앱스토어 심사용 개인정보 매니페스트 (수집하는 데이터 없음)
cp Resources/PrivacyInfo.xcprivacy "$APP/Contents/Resources/PrivacyInfo.xcprivacy"

# 아이콘: Xcode용 AppIcon.appiconset 하나만 관리하고, 여기서 .icns 로 만듭니다.
if [ -d Resources/AppIcon.appiconset ] && command -v iconutil >/dev/null; then
  ICONTMP="$(mktemp -d)/AppIcon.iconset"
  mkdir -p "$ICONTMP"
  cp Resources/AppIcon.appiconset/icon_*.png "$ICONTMP/"
  iconutil -c icns "$ICONTMP" -o "$APP/Contents/Resources/AppIcon.icns"
fi

xattr -cr "$APP"   # Finder 정보 등 확장 속성이 남아 있으면 codesign 이 실패합니다
# 앱스토어용과 같은 샌드박스 권한으로 서명합니다 (SANDBOX=0 이면 권한 없이 서명).
if [ "${SANDBOX:-1}" = "1" ]; then
  codesign --force --deep --sign - --entitlements "$ENTITLEMENTS" "$APP"
else
  codesign --force --deep --sign - "$APP"
fi
(cd dist && rm -f ComicPress.zip && ditto -c -k --norsrc --noextattr --keepParent ComicPress.app ComicPress.zip)
echo "✓ 완료: $APP"
