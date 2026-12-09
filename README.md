# ComicPress

스캔한 만화나 전자책 만화를 e잉크 리더에서 읽기 좋게 자동 보정해 주는 macOS 앱입니다.

## 할 수 있는 일

| 단계 | 내용 |
|---|---|
| 가져오기 | PDF, EPUB, CBZ/ZIP, CBR/RAR, CB7/7Z, JPG·PNG·WebP·HEIC·TIFF, 이미지 폴더 (끌어다 놓기 또는 ⌘O). 여러 권을 한 번에 넣을 수 있어요 |
| 일괄 변환 | 여러 권을 대기열에 넣고 동시에(1~4권) 변환합니다. 권마다 진행 상황이 목록에 보입니다 |
| 메타데이터 | 제목, 시리즈, 권 번호, 글, 그림, 출판사, 연도, 언어, 장르, 줄거리. 파일 이름과 기존 ComicInfo.xml / EPUB / PDF 정보에서 자동으로 채우고, 변환 중에도 고칠 수 있습니다. 여러 권을 선택해 공통 항목을 한 번에 넣거나 목록 순서대로 권 번호를 매길 수 있어요 |
| 앱 언어 | English, 한국어, 日本語, 简体中文, Français, Español (옵션 → 앱 → 언어, 또는 ⌘,) |
| 기울기 펴기 | 칸 테두리와 글줄의 가로·세로 투영으로 ±5° 안의 기울기를 0.05° 단위로 찾아 바로 세웁니다 |
| 테두리 자르기 | 흰 여백, 스캐너의 검은 테두리, 제본 그림자처럼 균일한 가장자리를 잘라내고 원하는 만큼 여백을 다시 붙입니다 |
| 화이트밸런스 | 종이 색(가장 밝은 5% 픽셀)을 찾아 누런기·푸른기를 중성 흰색으로 맞춥니다 |
| 자동 레벨 | 잉크는 진한 검정, 종이는 흰색이 되도록 맞추고, 중간톤 감마로 스크린톤을 e잉크에 맞게 진하게 합니다 |
| 조명 균일화 | 스캔할 때 생긴 그림자(제본 쪽, 모서리)를 종이 밝기 추정으로 나눠 평평한 흰색으로 만듭니다 |
| 권 전체 톤 맞추기 | 권에서 12쪽을 골라 종이색·검정·흰색 기준의 중앙값을 구하고, 튀는 페이지를 그 기준에 맞춥니다 |
| 대비 · 선명도 | 대비(contrast)와 선명도(clarity, 큰 반경 로컬 대비) 슬라이더 |
| 온라인 정보 | AniList(시리즈 정보), MangaDex(권별 표지, 한국어 제목), 카카오 책(국내 출간본: 권마다 제목·출판사·출간일·큰 표지, 0.9.4), Google Books(출간본 정보)에서 메타데이터와 표지를 가져옵니다. 버튼을 눌렀을 때만 검색어가 전송됩니다. 카카오 책만 무료 REST API 키가 필요합니다 ([Kakao Developers](https://developers.kakao.com/console/app)에서 앱을 만들고 REST API 키를 검색 창에 넣으면 키체인에 보관, 명령줄은 `KAKAO_REST_API_KEY` 환경 변수). 여러 권을 고르고 한 권을 적용하면 같은 출판사의 나머지 권을 권마다 찾아 넣습니다 |
| 흑백 자동 감지 | 컬러가 없는 페이지는 그레이스케일로 저장해 파일이 작아집니다 |
| 양면 분할 | 가로로 긴 펼침 페이지를 두 쪽으로 나눕니다 (오른쪽→왼쪽 / 왼쪽→오른쪽) |
| 리사이즈 | 기기 프리셋 해상도에 맞춰 Lanczos로 줄이고 살짝 선명하게 합니다 |
| 내보내기 | CBZ(ComicInfo.xml 포함), EPUB 3 고정 레이아웃, PDF(JPEG 그대로 포함), JPG 폴더 |

### 기기 프리셋 (0.10.1부터 화면 크기·해상도별)
기기 메뉴는 화면 크기별로 묶여 있고, 항목은 `해상도 · 기기 이름`입니다. 고르면 아래에 그 해상도를 쓰는 기기 목록과 인치·ppi가 나옵니다.

| 화면 | 해상도 | 대표 기기 |
|---|---|---|
| 5인치 미만 | 528×792 | Xteink X3 (3.7") |
| | 480×800 | Xteink X4 / X4 Pro (4.3") |
| 휴대폰형 6.1인치 | 824×1648 | BOOX Palma / Palma 2 / 2 Pro / Palma 3 |
| 6인치 | 1072×1448 | Kindle (2022·2024), Paperwhite 10세대 · Kobo Clara BW/2E/Colour · BOOX Go 6, Poke 5 |
| 6.8–7인치 | 1236×1648 | Kindle Paperwhite 11세대 |
| | 1272×1696 | Kindle Paperwhite 12세대 · Colorsoft |
| | 1264×1680 | Kindle Oasis · Kobo Libra 2/H2O/Colour · BOOX Go 7, Page, Leaf 2 |
| 7.8–8인치 | 1404×1872 / 1440×1920 | Supernote Nomad, A6 X · Kobo Sage, Forma |
| 10–11인치 | 1404×1872 | Supernote A5 X · BOOX Note Air, Go 10.3 · Kobo Elipsa 2E |
| | 1860×2480 / 1920×2560 / 1986×2648 | Kindle Scribe · Supernote Manta · Kindle Scribe 3 / Scribe Colorsoft |
| 13인치 | 2400×3200 | BOOX Note Max |

그 밖에 iPad 11"/13", 화면 비율(3:4, 2:3, 3:5, 9:16, A4), 직접 입력(가로×세로). 같은 해상도라도 회사별로 항목이 나뉘어 있어서, 고르면 그 기기에 맞는 형식이 자동으로 정해집니다.

### Kindle에서 전체 화면으로 보기
Kindle은 USB로 넣은 EPUB·CBZ를 열지 못하고, PDF는 자체 여백을 붙여 보여 줍니다.
**형식 → Kindle** 을 고르면 ComicPress가 Kindle 고정 레이아웃 AZW3(KF8)를 직접 만들어 여백 없이 전체 화면으로 보입니다.
다른 앱이 필요 없고 앱스토어판에서도 됩니다. 만든 .azw3 파일은 USB로 Kindle의 `documents` 폴더에 넣습니다.
개인용 빌드에는 예비로 **MOBI** 형식도 있습니다. Amazon의 무료 앱 [Kindle Previewer 3](https://www.amazon.com/Kindle-Previewer/b?node=21381691011) 안의 kindlegen으로 만듭니다.

### 사용법 (0.7.5)
1. 왼쪽에 만화 파일이나 폴더를 끌어다 놓거나 **파일 추가**를 누릅니다
2. 오른쪽 **1. 읽을 기기**에서 기기를 고르면 **2. 저장 형식**이 그 기기에 맞게 자동으로 바뀝니다 (목록에 "추천" 표시)
3. 가운데 **전후 비교**로 보정 결과를 확인하고, 필요하면 확대해서 자세히 봅니다
4. **변환**(여러 권이면 **N권 모두 변환**)을 누릅니다. 일부만 고르면 "선택한 N권만 변환"이 나타납니다

나머지 옵션은 모두 **고급 설정** 안에 있고, 기본값으로 대부분의 스캔본에 맞습니다.

### AI 확대 (0.9)
- 원본 페이지가 화면보다 많이 작으면(1.3배 넘게 키워야 할 때) 만화용 AI 모델로 4배 키운 뒤 화면 크기로 맞춥니다. 저해상도 스캔도 선과 글씨가 또렷해집니다
- 모델: Real-ESRGAN `realesr-animevideov3` (BSD-3, `Resources/ThirdPartyNotices.txt`)를 Core ML로 변환한 `Resources/ComicUpscaler.mlpackage` (1.3MB). 맥에서 직접 실행하며 인터넷을 쓰지 않습니다
- 흑백 페이지에 적용됩니다. 3. 화질과 용량 → "작은 원본은 AI로 선명하게 키우기"로 끌 수 있습니다 (명령줄 `--no-ai`)

### Xteink X4 (0.8)
- 기기를 **Xteink X4**로 고르면 저장 형식이 Xteink 전용 형식으로 자동 선택됩니다. 페이지를 미리 화면용으로 만들어 두기 때문에 EPUB·CBZ보다 넘김이 훨씬 빠릅니다 (EPUB은 기기가 페이지마다 그림을 직접 풀어 그려서 느림)
- **회색 4단계**(기본 켜짐, 0.8.3): `.xtch`로 저장해 글씨 가장자리가 매끄럽고 선명합니다. 끄면 흑백 `.xtc` (넘김이 가장 빠름, 글씨는 거침)
- **작은 화면 기기**(0.10): 화면 폭이 3인치 이하인 기기(Xteink X3·X4, BOOX Palma)는 아래의 칸 단위 읽기를 씁니다. 글씨 기준은 실제 크기(약 1.75mm)로 맞춰서 X4는 15px, Palma는 약 21px이 됩니다
- **어두운 여백·겹친 칸**(0.10.2): 칸 사이 여백이 검거나 회색인 페이지(회상 장면, 어두운 스캔)도 칸을 찾고, 한 줄 안에 위아래로 쌓인 칸도 따로 나눕니다. 글자 인식이 놓친 작은 말풍선 글씨는 글자 모양 분석으로 보충합니다
- **칸 단위로 크게 읽기**(기본 켜짐, 0.9.5): 기기를 세로로 든 채 읽습니다. 페이지의 칸(패널)을 흰 여백으로 찾고, macOS 글자 인식(Vision, 한·일·중·영)으로 칸마다 대사 글씨 크기를 잽니다. 한 글자가 화면에서 15px 이상으로 보이는 동안은 여러 칸을 나란히 또는 위아래로 한 화면에 담고, 작은 칸에 작은 글씨가 많으면 그 칸만 따로 최대 2.2배로 키워 보여줍니다. 큰 칸은 자르지 않습니다. 길고 납작한 칸은 글씨가 작아지므로 말풍선 사이(가장 빈 세로줄)를 잘라 대화 단위로 나눠 보여줍니다 (0.9.7). 칸을 찾기 어려운 페이지는 겹치는 4등분으로 나눕니다. 표지(첫 페이지)와 대사 없는 큰 그림(속표지, 한 장짜리 그림)은 나누지 않고 한 화면에 그대로 넣습니다
- **먼저 페이지 전체도 보여주기**(0.8.3부터 기본 꺼짐): 띠 앞에 페이지 전체를 한 번 넣습니다
- 미리보기의 **기기에서 보기**는 Xteink 형식일 때 기기에 찍히는 점 그대로 보여줍니다
- 명령줄: `--format xtc`, `--bw`(흑백), `--no-strips`(칸 나누기 끄기), `--overview`

### 0.7에서 추가된 것
- **펼침면(두 쪽 그림)**: 고급 설정 → 페이지에서 '두 쪽으로 나누기 / 돌려서 화면 가득 / 돌린 한 장 + 나눈 두 쪽 / 그대로' 선택 (`--spreads split|rotate|both|keep`)
- **여백 자르기를 권 전체에 고르게**: 여백이 큰 쪽만 크게 확대되지 않도록 권의 일반적인 여백까지만 자릅니다
- **Kindle 시리즈 정렬**: Kindle은 USB로 넣은 책을 시리즈로 묶지 않아서, 제목을 "시리즈 01"로 시작하게 해 서재에서 순서대로 보이게 합니다 (`--no-sort-title`로 끄기)
- **Kobo (KEPUB)** 형식과 Kobo·BOOX 기종 추가
- **기기에서 보기**: 미리보기에서 고른 기기 화면 비율과 e-ink 회색으로 결과를 확인
- **미리보기 확대**: 슬라이더(최대 800%), ⌘+ / ⌘− / ⌘0, 두 번 클릭, 핀치로 확대하고 끌기나 스크롤로 이동. 펼침면을 둘로 나눠도 원본과 같은 자리를 보여줌. 원본과 결과가 같은 위치를 같이 보여줘서 자르기·보정 결과를 세부까지 비교

### 파일 용량
- **옵션 → 파일 용량 → 이미지 화질**: 최고 화질 / 균형(기본) / 작은 파일 / 가장 작은 파일 / JPEG 품질 직접 지정
- **회색 단계 16**: 흑백 페이지를 e-ink 화면이 표시하는 16단계로 줄여 용량을 줄입니다
- **권당 용량 제한**: 켜면 정한 MB를 넘지 않도록 페이지별로 화질을 자동으로 낮춥니다
- 미리보기 아래에 이 페이지 용량과 권 전체 예상 용량이, 변환 중에는 권별 예상 용량이, 끝나면 실제 용량이 보입니다
- 명령줄: `--size best|balanced|small|smallest`, `--quality 0.8`, `--gray-levels 16`, `--max-mb 100`
맞춤 방식은 **화면 꽉 채우기** 가 기본이며, 페이지 비율이 화면과 다르면 가장자리를 최대 8%까지 잘라 맞춥니다.

### 기기별 추천 형식
- **Supernote**: PDF 또는 EPUB (Supernote는 CBZ를 읽지 못합니다)
- **Kindle**: Kindle 형식(AZW3). PDF도 되지만 Kindle이 여백을 붙입니다
- **Kobo / BOOX**: CBZ
- **Xteink X3 / X4**: XTC (Xteink 전용 형식)

## 앱스토어

앱스토어에 올릴 수 있도록 만들었습니다: 샌드박스 권한(사용자가 고른 파일만 읽기/쓰기)으로 서명하고, 비공개 API를 쓰지 않으며,
CBZ/ZIP/EPUB 압축은 앱 안의 코드로 풉니다. 실제 등록 절차는 [docs/APP_STORE.md](docs/APP_STORE.md)를 보세요.

## 빌드

Xcode 또는 Command Line Tools(Swift 5.9 이상)가 필요합니다. macOS 13 이상에서 동작합니다.

```bash
./build.sh
open dist/ComicPress.app
```

처음 열 때 "확인되지 않은 개발자" 경고가 나오면 Finder에서 앱을 우클릭 → 열기를 선택하세요.

## 명령줄 모드

```bash
dist/ComicPress.app/Contents/MacOS/ComicPress --convert 원피스01.cbz 스캔폴더/ --out ~/Desktop/out \
    --preset sn-manta --format pdf
dist/ComicPress.app/Contents/MacOS/ComicPress --convert --list-presets
```
옵션: `--ltr`, `--color`, `--gray`, `--no-deskew`, `--no-crop`, `--no-split`, `--format cbz|epub|pdf|folder`,
`--naming title|seriesVolume|original`, `--series`, `--volume`, `--writer`, `--title`, `--lang ko`

명령줄 모드는 `SANDBOX=0 ./build.sh` 로 빌드한 앱에서 쓰세요 (샌드박스 앱은 터미널에서 임의 경로를 읽을 수 없습니다).

## 구조

```
Sources/ComicPress/
  EntryPoint.swift      앱 시작, 명령줄 모드
  AppModel.swift        상태, 미리보기, 내보내기 작업
  Views.swift           SwiftUI 화면 (목록, 미리보기, 설정)
  Settings.swift        기기 프리셋, 옵션
  Importer.swift        PDF/EPUB/압축/이미지 가져오기
  ZipReader.swift       내장 ZIP 해제 (샌드박스용)
  Metadata.swift        메타데이터 모델, 파일 이름 분석, 기존 정보 읽기
  L10n.swift            6개 언어 번역
  ImageProcessor.swift  보정 파이프라인 (Core Image)
  Writers.swift         CBZ/EPUB/PDF/폴더 쓰기
  Exporter.swift        병렬 변환
```
외부 라이브러리 없이 Apple 프레임워크(SwiftUI, Core Image, PDFKit, ImageIO)만 사용합니다.
