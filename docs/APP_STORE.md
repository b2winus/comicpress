# Mac App Store 등록 가이드

## 이미 준비된 것
- App Sandbox + `files.user-selected.read-write` + `network.client`(온라인 메타데이터) 권한만 사용 (`Resources/ComicPress.entitlements`)
- 비공개 API 없음. SwiftUI, Core Image, PDFKit, ImageIO, Compression만 사용
- CBZ/ZIP/EPUB은 앱 안의 ZIP 해제 코드로 처리 (외부 도구 불필요)
- 6개 언어 UI, 앱 아이콘, `ITSAppUsesNonExemptEncryption = false`
- 최소 macOS 13
- 개인정보 매니페스트 `Resources/PrivacyInfo.xcprivacy` (수집 데이터 없음, UserDefaults·파일 크기 읽기 사유 표기) — build.sh가 앱에 넣습니다
- 6개 언어 등록 문구: `docs/APP_STORE_LISTING.md`, 개인정보 처리방침: `PRIVACY.md`

## 직접 하셔야 하는 것
1. **Apple Developer Program 가입** (연 US$99, 개인 가능): https://developer.apple.com/programs/
2. **Xcode 설치** (App Store에서 무료). 지금 Mac의 Command Line Tools만으로는 앱스토어용 서명·업로드를 못 합니다.
3. **번들 ID 정하기**: 지금은 `app.comicpress.ComicPress`. 소유한 도메인 기준으로 바꾸는 것을 권장 (예: `com.<이름>.ComicPress`).
4. **App Store Connect에서 앱 생성**: 이름, 카테고리(그래픽 및 디자인 또는 도서), 가격, 개인정보 처리방침 URL(데이터 수집 없음으로 표시 가능).
5. **Xcode로 아카이브 → 업로드**: Package.swift를 Xcode로 열거나, Claude에게 Xcode 프로젝트 파일 생성을 요청하세요.
6. **스크린샷** (1280×800 이상) 과 설명 6개 언어.

## 개인정보 (App Store Connect의 "앱 개인정보")
- 수집하는 데이터 없음. 온라인 검색 시 검색어만 AniList / MangaDex / Google Books로 전송되고 저장하지 않습니다.

## 심사에서 주의할 점
- MangaDex 표지는 MangaDex 이용약관상 개인 이용 범위로 쓰는 것이 안전합니다. 앱 설명에 "사용자가 소유한 책의 표지를 보완"하는 기능이라고 쓰세요.
- **CBR/7Z**: macOS 내장 `tar`를 실행해 풉니다. 샌드박스에서 동작은 하지만, 심사 리스크를 줄이려면 앱스토어판에서는 CBR을 빼거나 libarchive를 앱에 포함하는 방법이 있습니다.
- 앱 이름 "ComicPress"가 이미 등록되어 있는지 App Store Connect에서 먼저 확인하세요.
- 저작권: 앱은 사용자가 가진 파일만 변환한다는 점을 설명에 명확히 쓰세요.

## 빌드 종류 (0.4부터)
- `./build.sh` : 개인용. 예비 MOBI 형식(kindlegen)이 /tmp에 임시 파일을 쓰기 때문에 `/private/tmp/` 임시 예외 권한이 들어갑니다.
- `APPSTORE=1 ./build.sh` : 앱스토어용. 예외 권한 없이 엄격한 샌드박스(`Resources/ComicPress-AppStore.entitlements`)로 서명하고, MOBI(kindlegen) 형식만 뺍니다.
  Kindle 형식(AZW3)은 앱이 직접 만들기 때문에 앱스토어판에서도 그대로 됩니다.
