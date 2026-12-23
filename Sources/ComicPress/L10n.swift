import Foundation

/// In-app language, switchable at runtime without restarting.
enum AppLanguage: String, CaseIterable, Identifiable, Codable {
    case system, en, ko, ja, zh, fr, es

    var id: String { rawValue }

    var nativeName: String {
        switch self {
        case .system: return L("System default")
        case .en: return "English"
        case .ko: return "한국어"
        case .ja: return "日本語"
        case .zh: return "简体中文"
        case .fr: return "Français"
        case .es: return "Español"
        }
    }

    /// The concrete language used for text (`.system` resolved from macOS preferences).
    var resolved: AppLanguage {
        guard self == .system else { return self }
        for pref in Locale.preferredLanguages {
            for l in [AppLanguage.en, .ko, .ja, .zh, .fr, .es] where pref.hasPrefix(l.rawValue) { return l }
        }
        return .en
    }

    var localeID: String {
        switch resolved {
        case .zh: return "zh-Hans"
        default: return resolved.rawValue
        }
    }

    private static let key = "ComicPress.language"

    static func load() -> AppLanguage {
        AppLanguage(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .system
    }

    func save() { UserDefaults.standard.set(rawValue, forKey: Self.key) }
}

enum L10n {
    static var current: AppLanguage = AppLanguage.load().resolved

    static func lookup(_ key: String) -> String {
        let lang = current
        guard lang != .en, lang != .system, let row = table[key] else { return key }
        let i: Int
        switch lang {
        case .ko: i = 0
        case .ja: i = 1
        case .zh: i = 2
        case .fr: i = 3
        case .es: i = 4
        default: return key
        }
        return row[i]
    }

    /// English key → [ko, ja, zh-Hans, fr, es]
    static let table: [String: [String]] = [
        "%d page(s) could not be read and were skipped": ["읽지 못한 페이지 %d쪽을 건너뛰었습니다", "読み込めなかった %d ページをスキップしました", "已跳过 %d 个无法读取的页面", "%d page(s) illisible(s) ignorée(s)", "Se omitieron %d página(s) que no se pudieron leer"],
        "Saved, but %@ is still over the %d MB limit at the lowest quality.": ["저장했지만 가장 낮은 화질에서도 %@로 %d MB 제한을 넘습니다.", "保存しましたが、最低画質でも %@ で %d MB の上限を超えています。", "已保存，但即使使用最低画质，%@ 仍超过 %d MB 上限。", "Enregistré, mais %@ dépasse encore la limite de %d Mo, même en qualité minimale.", "Guardado, pero %@ sigue superando el límite de %d MB incluso con la calidad mínima."],
        "%d pages": ["%d쪽", "%d ページ", "%d 页", "%d pages", "%d páginas"],
        "%d volume(s)": ["%d권", "%d 冊", "%d 卷", "%d volume(s)", "%d volumen(es)"],
        "%d volumes selected. Fields you fill in here are applied to all of them.": ["%d권을 선택했습니다. 여기에 입력한 항목은 선택한 모든 권에 적용됩니다.", "%d 冊を選択中です。ここで入力した項目は選択したすべての巻に適用されます。", "已选择 %d 卷。此处填写的字段将应用到所有选中的卷。", "%d volumes sélectionnés. Les champs remplis ici s’appliquent à tous.", "%d volúmenes seleccionados. Los campos que rellenes aquí se aplican a todos."],
        "All (%d)": ["전체 (%d)", "すべて (%d)", "全部 (%d)", "Tout (%d)", "Todo (%d)"],
        "App": ["앱", "アプリ", "应用", "App", "App"],
        "Apply to %d Volumes": ["%d권에 적용", "%d 冊に適用", "应用到 %d 卷", "Appliquer à %d volumes", "Aplicar a %d volúmenes"],
        "Artist": ["그림", "作画", "作画", "Dessinateur", "Dibujante"],
        "Aspect ratios": ["화면 비율", "画面比率", "屏幕比例", "Formats d’écran", "Proporciones"],
        "Auto levels (true black and white)": ["자동 레벨 (검정/흰색 맞춤)", "自動レベル補正（黒と白を合わせる）", "自动色阶（纯黑与纯白）", "Niveaux auto (noir et blanc purs)", "Niveles automáticos (negro y blanco puros)"],
        "Book": ["책", "本", "书籍", "Livre", "Libro"],
        "Borders cropped": ["테두리 자름", "余白をトリミング", "已裁切边框", "Bords rognés", "Bordes recortados"],
        "Cancel": ["취소", "キャンセル", "取消", "Annuler", "Cancelar"],
        "Cancelled": ["취소됨", "キャンセル済み", "已取消", "Annulé", "Cancelado"],
        "Choose Files…": ["파일 선택…", "ファイルを選択…", "选择文件…", "Choisir des fichiers…", "Elegir archivos…"],
        "Choose a folder for %d volume(s) as %@": ["%d권을 %@(으)로 저장할 폴더를 선택하세요", "%d 冊を %@ で保存するフォルダを選択してください", "选择保存 %d 卷 %@ 文件的文件夹", "Choisissez un dossier pour %d volume(s) en %@", "Elige una carpeta para %d volumen(es) en %@"],
        "Choose comic files (PDF, EPUB, CBZ/ZIP, CBR, images) or image folders": ["만화 파일(PDF, EPUB, CBZ/ZIP, CBR, 이미지)이나 이미지 폴더를 선택하세요", "漫画ファイル（PDF、EPUB、CBZ/ZIP、CBR、画像）または画像フォルダを選択してください", "选择漫画文件（PDF、EPUB、CBZ/ZIP、CBR、图片）或图片文件夹", "Choisissez des fichiers BD (PDF, EPUB, CBZ/ZIP, CBR, images) ou des dossiers d’images", "Elige archivos de cómic (PDF, EPUB, CBZ/ZIP, CBR, imágenes) o carpetas de imágenes"],
        "Color": ["컬러", "カラー", "彩色", "Couleur", "Color"],
        "Comma separated": ["쉼표로 구분", "カンマ区切り", "用逗号分隔", "Séparés par des virgules", "Separados por comas"],
        "Converting %d / %d volumes": ["%d / %d권 변환 중", "%d / %d 冊を変換中", "正在转换 %d / %d 卷", "Conversion %d / %d volumes", "Convirtiendo %d / %d volúmenes"],
        "Could not extract the archive: %@": ["압축을 풀지 못했습니다: %@", "アーカイブを展開できませんでした: %@", "无法解压文件：%@", "Impossible d’extraire l’archive : %@", "No se pudo extraer el archivo: %@"],
        "Crop borders automatically": ["테두리 자동 자르기", "余白を自動トリミング", "自动裁切边框", "Rogner les bords automatiquement", "Recortar bordes automáticamente"],
        "Custom size": ["직접 입력", "カスタムサイズ", "自定义尺寸", "Taille personnalisée", "Tamaño personalizado"],
        "Darken midtones": ["중간톤 진하게", "中間調を濃く", "加深中间调", "Assombrir les tons moyens", "Oscurecer medios tonos"],
        "Description": ["설명", "説明", "描述", "Description", "Descripción"],
        "Deskewed %@°": ["기울기 %@° 보정", "傾き %@° を補正", "已校正倾斜 %@°", "Redressé de %@°", "Enderezado %@°"],
        "Detect automatically": ["자동 감지", "自動検出", "自动检测", "Détection automatique", "Detectar automáticamente"],
        "Device / ratio": ["기기 / 비율", "端末 / 比率", "设备 / 比例", "Appareil / format", "Dispositivo / proporción"],
        "Done": ["완료", "完了", "完成", "Terminé", "Listo"],
        "Drag volumes in the list to change their order.": ["목록에서 권을 끌어 순서를 바꿀 수 있어요.", "リストで巻をドラッグすると順番を変更できます。", "在列表中拖动卷可调整顺序。", "Faites glisser les volumes dans la liste pour changer leur ordre.", "Arrastra los volúmenes en la lista para cambiar su orden."],
        "Drop comic files here": ["만화 파일을 여기로 끌어다 놓으세요", "ここに漫画ファイルをドロップ", "将漫画文件拖到这里", "Déposez vos fichiers BD ici", "Suelta aquí tus archivos de cómic"],
        "Enlarge small images": ["작은 이미지 확대", "小さい画像を拡大", "放大小图片", "Agrandir les petites images", "Ampliar imágenes pequeñas"],
        "Export": ["내보내기", "書き出す", "导出", "Exporter", "Exportar"],
        "Export %d Selected": ["선택한 %d권 내보내기", "選択した %d 冊を書き出す", "导出所选 %d 卷", "Exporter %d sélectionnés", "Exportar %d seleccionados"],
        "Export All": ["모두 내보내기", "すべて書き出す", "全部导出", "Tout exporter", "Exportar todo"],
        "Export All…": ["모두 내보내기…", "すべて書き出す…", "全部导出…", "Tout exporter…", "Exportar todo…"],
        "Export Selected…": ["선택한 권 내보내기…", "選択した巻を書き出す…", "导出所选…", "Exporter la sélection…", "Exportar selección…"],
        "Export cancelled. %d volume(s) finished before cancelling.": ["내보내기를 취소했습니다. 취소 전에 %d권은 저장되었습니다.", "書き出しをキャンセルしました。キャンセル前に %d 冊が保存されました。", "已取消导出。取消前已完成 %d 卷。", "Export annulé. %d volume(s) terminé(s) avant l’annulation.", "Exportación cancelada. %d volumen(es) terminados antes de cancelar."],
        "Export every volume (⌘E)": ["모든 권 내보내기 (⌘E)", "すべての巻を書き出す (⌘E)", "导出所有卷 (⌘E)", "Exporter tous les volumes (⌘E)", "Exportar todos los volúmenes (⌘E)"],
        "File name": ["파일 이름", "ファイル名", "文件名", "Nom du fichier", "Nombre de archivo"],
        "File not found": ["파일을 찾을 수 없습니다", "ファイルが見つかりません", "找不到文件", "Fichier introuvable", "Archivo no encontrado"],
        "Fill the screen (add margins)": ["화면 크기로 채움 (여백 추가)", "画面サイズに合わせる（余白を追加）", "填满屏幕（添加边距）", "Remplir l’écran (ajouter des marges)", "Llenar la pantalla (añadir márgenes)"],
        "Fit": ["맞춤 방식", "フィット", "适配方式", "Ajustement", "Ajuste"],
        "Fit inside the screen": ["화면 안에 맞춤", "画面内に収める", "适应屏幕", "Ajuster à l’écran", "Ajustar a la pantalla"],
        "Format": ["형식", "形式", "格式", "Format", "Formato"],
        "Genre": ["장르", "ジャンル", "类型", "Genre", "Género"],
        "Grayscale": ["흑백", "グレースケール", "灰度", "Niveaux de gris", "Escala de grises"],
        "Height": ["높이", "高さ", "高度", "Hauteur", "Alto"],
        "Import": ["가져오기", "読み込む", "导入", "Importer", "Importar"],
        "Import comic files to preview them here": ["만화 파일을 가져오면 여기에서 미리 볼 수 있어요", "漫画ファイルを読み込むとここでプレビューできます", "导入漫画文件后可在此预览", "Importez des fichiers BD pour les prévisualiser ici", "Importa archivos de cómic para verlos aquí"],
        "Import files or folders (⌘O)": ["파일 또는 폴더 가져오기 (⌘O)", "ファイルまたはフォルダを読み込む (⌘O)", "导入文件或文件夹 (⌘O)", "Importer des fichiers ou dossiers (⌘O)", "Importar archivos o carpetas (⌘O)"],
        "Importing…": ["가져오는 중…", "読み込み中…", "正在导入…", "Importation…", "Importando…"],
        "Import…": ["가져오기…", "読み込む…", "导入…", "Importer…", "Importar…"],
        "JPEG quality": ["JPEG 품질", "JPEG 品質", "JPEG 质量", "Qualité JPEG", "Calidad JPEG"],
        "JPG folder": ["JPG 폴더", "JPG フォルダ", "JPG 文件夹", "Dossier JPG", "Carpeta JPG"],
        "Keep color": ["컬러 유지", "カラーを保持", "保留彩色", "Garder la couleur", "Mantener color"],
        "Language": ["언어", "言語", "语言", "Langue", "Idioma"],
        "Left to right (comics, webtoon)": ["왼쪽→오른쪽 (한국/미국 만화)", "左→右（コミック、ウェブトゥーン）", "从左到右（美漫、条漫）", "Gauche à droite (BD, webtoon)", "Izquierda a derecha (cómic, webtoon)"],
        "Margin to keep": ["남길 여백", "残す余白", "保留边距", "Marge à conserver", "Margen a conservar"],
        "Metadata": ["메타데이터", "メタデータ", "元数据", "Métadonnées", "Metadatos"],
        "Multiple values": ["여러 값", "複数の値", "多个值", "Valeurs multiples", "Varios valores"],
        "Next page ( ] )": ["다음 페이지 ( ] )", "次のページ ( ] )", "下一页 ( ] )", "Page suivante ( ] )", "Página siguiente ( ] )"],
        "No image pages were found": ["이미지 페이지를 찾지 못했습니다", "画像ページが見つかりませんでした", "未找到图片页面", "Aucune page image trouvée", "No se encontraron páginas de imagen"],
        "Not a ZIP archive": ["ZIP 파일이 아닙니다", "ZIP アーカイブではありません", "不是 ZIP 压缩文件", "Ce n’est pas une archive ZIP", "No es un archivo ZIP"],
        "Number in List Order": ["목록 순서대로 번호 매기기", "リスト順に番号を振る", "按列表顺序编号", "Numéroter dans l’ordre de la liste", "Numerar en el orden de la lista"],
        "OK": ["확인", "OK", "好", "OK", "Aceptar"],
        "Options": ["옵션", "オプション", "选项", "Options", "Opciones"],
        "Original": ["원본", "元画像", "原图", "Original", "Original"],
        "Original file name": ["원래 파일 이름", "元のファイル名", "原文件名", "Nom de fichier d’origine", "Nombre de archivo original"],
        "Page %d": ["%d쪽", "%d ページ", "第 %d 页", "Page %d", "Página %d"],
        "Pages": ["페이지", "ページ", "页面", "Pages", "Páginas"],
        "People": ["사람", "作者", "人员", "Auteurs", "Autores"],
        "Previous page ( [ )": ["이전 페이지 ( [ )", "前のページ ( [ )", "上一页 ( [ )", "Page précédente ( [ )", "Página anterior ( [ )"],
        "Problem": ["문제 있음", "問題あり", "有问题", "Problème", "Problema"],
        "Problems:": ["문제:", "問題:", "问题：", "Problèmes :", "Problemas:"],
        "Publisher": ["출판사", "出版社", "出版社", "Éditeur", "Editorial"],
        "Read Series and Volume from File Name": ["파일 이름에서 시리즈와 권 번호 읽기", "ファイル名からシリーズと巻数を読み取る", "从文件名读取系列和卷号", "Lire la série et le tome depuis le nom du fichier", "Leer serie y volumen del nombre de archivo"],
        "Read Series and Volume from File Names": ["파일 이름에서 시리즈와 권 번호 읽기", "ファイル名からシリーズと巻数を読み取る", "从文件名读取系列和卷号", "Lire la série et le tome depuis les noms de fichiers", "Leer serie y volumen de los nombres de archivo"],
        "Reading device": ["읽을 기기", "読書端末", "阅读设备", "Liseuse", "Dispositivo de lectura"],
        "Reading direction": ["읽는 방향", "読む方向", "阅读方向", "Sens de lecture", "Dirección de lectura"],
        "Remove": ["빼기", "削除", "移除", "Retirer", "Quitar"],
        "Remove from List": ["목록에서 빼기", "リストから削除", "从列表中移除", "Retirer de la liste", "Quitar de la lista"],
        "Remove selected volumes from the list": ["선택한 권을 목록에서 빼기", "選択した巻をリストから削除", "从列表中移除所选卷", "Retirer les volumes sélectionnés de la liste", "Quitar los volúmenes seleccionados de la lista"],
        "Reset to Defaults": ["기본값으로 되돌리기", "初期設定に戻す", "恢复默认设置", "Rétablir les valeurs par défaut", "Restablecer valores predeterminados"],
        "Result": ["보정 결과", "補正結果", "处理结果", "Résultat", "Resultado"],
        "Right to left (manga)": ["오른쪽→왼쪽 (일본 만화)", "右→左（日本の漫画）", "从右到左（日漫）", "Droite à gauche (manga)", "Derecha a izquierda (manga)"],
        "Save Here": ["여기에 저장", "ここに保存", "保存到这里", "Enregistrer ici", "Guardar aquí"],
        "Saved %d volume(s).": ["%d권을 저장했습니다.", "%d 冊を保存しました。", "已保存 %d 卷。", "%d volume(s) enregistré(s).", "Se guardaron %d volumen(es)."],
        "Saved into ComicInfo.xml (CBZ), the EPUB package and PDF properties.": ["CBZ의 ComicInfo.xml, EPUB 패키지, PDF 속성에 저장됩니다.", "CBZ の ComicInfo.xml、EPUB パッケージ、PDF のプロパティに保存されます。", "将写入 CBZ 的 ComicInfo.xml、EPUB 包信息和 PDF 属性。", "Enregistré dans ComicInfo.xml (CBZ), le paquet EPUB et les propriétés PDF.", "Se guarda en ComicInfo.xml (CBZ), el paquete EPUB y las propiedades del PDF."],
        "Scan cleanup": ["스캔 보정", "スキャン補正", "扫描修正", "Nettoyage des scans", "Limpieza de escaneos"],
        "Select a volume on the left": ["왼쪽에서 권을 선택하세요", "左側で巻を選択してください", "请在左侧选择一卷", "Sélectionnez un volume à gauche", "Selecciona un volumen a la izquierda"],
        "Select one or more volumes on the left": ["왼쪽에서 하나 이상의 권을 선택하세요", "左側で1冊以上選択してください", "请在左侧选择一卷或多卷", "Sélectionnez un ou plusieurs volumes à gauche", "Selecciona uno o más volúmenes a la izquierda"],
        "Series": ["시리즈", "シリーズ", "系列", "Série", "Serie"],
        "Series + volume": ["시리즈 + 권 번호", "シリーズ + 巻数", "系列 + 卷号", "Série + tome", "Serie + volumen"],
        "Shared fields": ["공통 항목", "共通項目", "共同字段", "Champs communs", "Campos comunes"],
        "Sharpen": ["선명하게", "シャープ", "锐化", "Netteté", "Enfocar"],
        "Whole page": ["전체 보기", "全体表示", "整页", "Page entière", "Página completa"],
        "Zoom in (⌘+)": ["확대 (⌘+)", "拡大 (⌘+)", "放大 (⌘+)", "Zoom avant (⌘+)", "Acercar (⌘+)"],
        "Zoom out (⌘−)": ["축소 (⌘−)", "縮小 (⌘−)", "缩小 (⌘−)", "Zoom arrière (⌘−)", "Alejar (⌘−)"],
        "Back to whole page (⌘0)": ["전체 페이지로 돌아가기 (⌘0)", "ページ全体に戻る (⌘0)", "返回整页 (⌘0)", "Revenir à la page entière (⌘0)", "Volver a la página completa (⌘0)"],
        "Zoom in to check details. Drag the page to move around.": ["확대해서 세부를 확인하세요. 페이지를 끌어서 이동하고, 두 번 클릭하면 그 자리를 확대합니다.", "拡大して細部を確認できます。ドラッグで移動、ダブルクリックでその位置を拡大します。", "放大查看细节。拖动页面可移动,双击可放大该位置。", "Zoomez pour vérifier les détails. Faites glisser la page pour vous déplacer, double-cliquez pour zoomer à cet endroit.", "Acerca para revisar los detalles. Arrastra la página para moverte y haz doble clic para acercar ese punto."],
        "Add Files": ["파일 추가", "ファイルを追加", "添加文件", "Ajouter des fichiers", "Añadir archivos"],
        "Before / After": ["전후 비교", "補正前後", "前后对比", "Avant / après", "Antes / después"],
        "What was fixed": ["자동 보정 내용", "自動補正の内容", "自动修正内容", "Corrections appliquées", "Correcciones aplicadas"],
        "Estimated size ≈ %@": ["예상 용량 ≈ %@", "予想サイズ ≈ %@", "预计大小 ≈ %@", "Taille estimée ≈ %@", "Tamaño estimado ≈ %@"],
        "1. Reading device": ["1. 읽을 기기", "1. 読む端末", "1. 阅读设备", "1. Liseuse", "1. Dispositivo de lectura"],
        "2. Save as": ["2. 저장 형식", "2. 保存形式", "2. 保存格式", "2. Format", "2. Formato"],
        "3. Quality and size": ["3. 화질과 용량", "3. 画質とサイズ", "3. 画质与大小", "3. Qualité et taille", "3. Calidad y tamaño"],
        "%@ (recommended)": ["%@ (추천)", "%@(おすすめ)", "%@(推荐)", "%@ (recommandé)", "%@ (recomendado)"],
        "Convert All %d Volumes": ["%d권 모두 변환", "%d 冊すべて変換", "全部转换 %d 卷", "Convertir les %d volumes", "Convertir los %d volúmenes"],
        "Only the %d selected": ["선택한 %d권만 변환", "選択した %d 冊だけ変換", "仅转换选中的 %d 卷", "Seulement les %d sélectionnés", "Solo los %d seleccionados"],
        "Read panel by panel": ["칸 단위로 크게 읽기", "コマごとに大きく読む", "逐格放大阅读", "Lire case par case", "Leer viñeta a viñeta"],
        "Panels are shown upright in reading order. Text recognition finds the lettering: panels share a screen while their text stays readable, a small panel full of text gets a screen of its own, and big panels are never cut. The cover and big pictures without dialogue stay whole.": ["칸을 읽는 순서대로 세로 화면에 보여줍니다. 글자 인식(AI)으로 대사를 찾아, 글씨가 읽기 좋은 크기로 보이는 동안은 여러 칸을 한 화면에 담고, 작은 칸에 글씨가 많으면 그 칸만 따로 크게 보여줘요. 큰 칸은 자르지 않아요. 표지와 대사 없는 큰 그림은 통째로 넣어요.", "コマを読む順に縦画面で表示します。文字認識でセリフを見つけ、文字が読みやすい大きさのうちは複数のコマを1画面にまとめ、小さなコマに文字が多ければそのコマだけを大きく表示します。大きなコマは切りません。表紙とセリフのない大きな絵はそのまま入れます。", "按阅读顺序竖屏显示各格。用文字识别找到对白：文字够大时几格合在一屏，小格里字多就单独放大一屏，大格不切开。封面和没有对白的大图保持整页。", "Les cases s’affichent à la verticale dans l’ordre de lecture. La reconnaissance de texte repère les bulles : plusieurs cases partagent un écran tant que le texte reste lisible, une petite case pleine de texte a son propre écran, et les grandes cases ne sont jamais coupées. La couverture et les grandes images sans dialogue restent entières.", "Las viñetas se muestran en vertical en orden de lectura. El reconocimiento de texto encuentra los diálogos: varias viñetas comparten pantalla mientras el texto se lee bien, una viñeta pequeña con mucho texto tiene su propia pantalla y las viñetas grandes nunca se cortan. La portada y las imágenes grandes sin diálogo se dejan enteras."],
        "Split into %d screens for the small screen": ["작은 화면용으로 %d개 화면으로 나눔", "小さな画面用に %d 画面に分割", "为小屏分成 %d 屏", "Découpée en %d écrans pour le petit écran", "Dividida en %d pantallas para la pantalla pequeña"],
        "Enlarge small scans with AI": ["작은 원본은 AI로 선명하게 키우기", "小さな原稿は AI で鮮明に拡大", "小尺寸原图用 AI 清晰放大", "Agrandir les petits scans avec l’IA", "Ampliar escaneos pequeños con IA"],
        "When a page is much smaller than the screen, an AI model made for comics enlarges it so lines and letters stay crisp. Conversion takes longer.": ["페이지가 화면보다 많이 작으면 만화용 AI 모델로 키워서 선과 글씨를 또렷하게 유지합니다. 변환 시간이 더 걸려요.", "ページが画面よりかなり小さいとき、漫画用の AI モデルで拡大して線と文字をくっきり保ちます。変換に時間がかかります。", "页面比屏幕小很多时，用漫画专用 AI 模型放大，让线条和文字保持清晰。转换会更慢。", "Quand une page est bien plus petite que l’écran, un modèle d’IA conçu pour la BD l’agrandit en gardant traits et lettres nets. La conversion est plus longue.", "Cuando una página es mucho más pequeña que la pantalla, un modelo de IA para cómics la amplía manteniendo nítidos trazos y letras. La conversión tarda más."],
        "Xteink's own format: pages made ready for the X4 screen, so they turn fastest. Copy it to the reader's SD card.": ["Xteink 전용 형식: X4 화면용으로 미리 만들어 둔 페이지라 넘김이 가장 빠릅니다. 기기의 SD 카드에 복사하세요.", "Xteink 専用形式：X4 の画面用にあらかじめ用意したページなので、ページ送りが最も速くなります。SD カードにコピーしてください。", "Xteink 专用格式：页面已为 X4 屏幕预先制作，翻页最快。请复制到阅读器的 SD 卡。", "Format propre à Xteink : pages prêtes pour l’écran du X4, elles se tournent le plus vite. Copiez-le sur la carte SD.", "Formato propio de Xteink: páginas listas para la pantalla del X4, así pasan más rápido. Cópialo a la tarjeta SD."],
        "4 grey levels (smoother, sharper text)": ["회색 4단계 (글씨가 더 매끄럽고 선명)", "グレー4階調（文字がなめらかで鮮明）", "4 级灰度（文字更平滑清晰）", "4 niveaux de gris (texte plus net et lisse)", "4 niveles de gris (texto más nítido y suave)"],
        "Saved as .xtch. Page turns take a moment longer than black and white.": [".xtch로 저장됩니다. 흑백보다 페이지 넘김이 조금 더 걸려요.", ".xtch で保存されます。白黒より少しページ送りに時間がかかります。", "保存为 .xtch。翻页比黑白稍慢一点。", "Enregistré en .xtch. Les pages se tournent un peu moins vite qu’en noir et blanc.", "Se guarda como .xtch. Las páginas pasan un poco más lento que en blanco y negro."],
        "Black and white only: the fastest page turns, but text edges are rougher.": ["흑백만 사용: 페이지 넘김은 가장 빠르지만 글씨 가장자리가 거칠어요.", "白黒のみ：ページ送りは最速ですが、文字の縁が粗くなります。", "仅黑白：翻页最快，但文字边缘较粗糙。", "Noir et blanc seulement : pages les plus rapides, mais bords du texte plus grossiers.", "Solo blanco y negro: las páginas pasan más rápido, pero los bordes del texto son más ásperos."],
        "On a small reader, pictures in EPUB, CBZ or PDF are decoded by the reader on every new page, so page turns are slow. The Xteink format is ready to show and turns fastest.": ["작은 리더기에서는 EPUB·CBZ·PDF의 그림을 기기가 새 페이지마다 직접 풀어서 그리기 때문에 넘김이 느립니다. Xteink 형식은 바로 표시할 수 있어 가장 빠릅니다.", "小型リーダーでは EPUB・CBZ・PDF の画像を端末がページごとに展開するため、ページ送りが遅くなります。Xteink 形式はそのまま表示でき、最も速く動きます。", "在小型阅读器上，EPUB、CBZ、PDF 的图片每翻一页都要由设备解码，所以翻页慢。Xteink 格式可直接显示，翻页最快。", "Sur une petite liseuse, les images EPUB, CBZ ou PDF sont décodées à chaque page : les pages tournent lentement. Le format Xteink est prêt à afficher et le plus rapide.", "En un lector pequeño, las imágenes de EPUB, CBZ o PDF se decodifican en cada página, así que pasan lento. El formato Xteink está listo para mostrar y es el más rápido."],
        "%@ · 4 greys, as the reader shows them": ["%@ · 기기에 보이는 그대로 (회색 4단계)", "%@ · 端末での表示どおり（グレー4階調）", "%@ · 与阅读器显示一致（4 级灰度）", "%@ · 4 gris, comme sur la liseuse", "%@ · 4 grises, como en el lector"],
        "%@ · black and white, as the reader shows them": ["%@ · 기기에 보이는 그대로 (흑백)", "%@ · 端末での表示どおり（白黒）", "%@ · 与阅读器显示一致（黑白）", "%@ · noir et blanc, comme sur la liseuse", "%@ · blanco y negro, como en el lector"],
        "Show the whole page first": ["먼저 페이지 전체도 보여주기", "最初にページ全体も表示", "先显示整页", "Afficher d’abord la page entière", "Mostrar primero la página completa"],
        "Cut into %d strips for the small screen": ["작은 화면용으로 %d개로 나눔", "小さな画面用に %d 分割", "为小屏切成 %d 条", "Découpée en %d bandes pour le petit écran", "Dividida en %d franjas para la pantalla pequeña"],
        "Side by Side": ["나란히", "並べて表示", "并排", "Côte à côte", "Lado a lado"],
        "Small readers": ["소형 리더", "小型リーダー", "小屏阅读器", "Petites liseuses", "Lectores pequeños"],
        "Some files could not be imported.": ["일부 파일을 가져오지 못했습니다.", "一部のファイルを読み込めませんでした。", "部分文件无法导入。", "Certains fichiers n’ont pas pu être importés.", "Algunos archivos no se pudieron importar."],
        "Source": ["원본 파일", "元ファイル", "源文件", "Source", "Origen"],
        "Split two-page spreads": ["양면 펼침 페이지 나누기", "見開きページを分割", "拆分跨页", "Séparer les doubles pages", "Dividir páginas dobles"],
        "Spread split into 2 pages": ["양면 → 2쪽 분할", "見開きを2ページに分割", "跨页已拆为 2 页", "Double page séparée en 2", "Página doble dividida en 2"],
        "Start at %d": ["%d부터 시작", "%d から開始", "从 %d 开始", "Commencer à %d", "Empezar en %d"],
        "Straighten tilted pages": ["기울기 자동 펴기", "傾きを自動補正", "自动校正倾斜", "Redresser les pages inclinées", "Enderezar páginas inclinadas"],
        "Summary": ["줄거리", "あらすじ", "简介", "Résumé", "Sinopsis"],
        "Pocket readers (under 5\")": ["포켓 리더 (5인치 미만)", "ポケットリーダー（5インチ未満）", "口袋阅读器（5 英寸以下）", "Liseuses de poche (moins de 5\")", "Lectores de bolsillo (menos de 5\")"],
        "Phone-shaped (6.1\")": ["휴대폰형 (6.1인치)", "スマホ型（6.1インチ）", "手机形（6.1 英寸）", "Format téléphone (6,1\")", "Formato teléfono (6,1\")"],
        "6\" readers": ["6인치", "6インチ", "6 英寸", "6\"", "6\""],
        "6.8–7\" readers": ["6.8–7인치", "6.8〜7インチ", "6.8–7 英寸", "6,8–7\"", "6,8–7\""],
        "7.8–8\" readers": ["7.8–8인치", "7.8〜8インチ", "7.8–8 英寸", "7,8–8\"", "7,8–8\""],
        "10–11\" readers": ["10–11인치", "10〜11インチ", "10–11 英寸", "10–11\"", "10–11\""],
        "13\" readers": ["13인치", "13インチ", "13 英寸", "13\"", "13\""],
        "Devices: %@": ["해당 기기: %@", "対応機種: %@", "适用设备：%@", "Appareils : %@", "Dispositivos: %@"],
        "Kobo Colour": ["Kobo 컬러", "Kobo カラー", "Kobo 彩色", "Kobo Couleur", "Kobo Color"],
        "Tablets": ["태블릿", "タブレット", "平板电脑", "Tablettes", "Tabletas"],
        "Screen %@ pixels": ["화면 %@ 픽셀", "画面 %@ ピクセル", "屏幕 %@ 像素", "Écran %@ pixels", "Pantalla de %@ píxeles"],
        "Target %d×%d": ["목표 %d×%d", "出力 %d×%d", "目标 %d×%d", "Cible %d×%d", "Destino %d×%d"],
        "The archive is damaged": ["압축 파일이 손상되었습니다", "アーカイブが破損しています", "压缩文件已损坏", "L’archive est endommagée", "El archivo está dañado"],
        "The file could not be opened": ["파일을 열 수 없습니다", "ファイルを開けませんでした", "无法打开文件", "Impossible d’ouvrir le fichier", "No se pudo abrir el archivo"],
        "Title": ["제목", "タイトル", "标题", "Titre", "Título"],
        "Unsupported ZIP feature: %@": ["지원하지 않는 ZIP 기능: %@", "未対応の ZIP 機能: %@", "不支持的 ZIP 功能：%@", "Fonction ZIP non prise en charge : %@", "Función ZIP no compatible: %@"],
        "Unsupported format (.%@)": ["지원하지 않는 형식입니다 (.%@)", "未対応の形式です (.%@)", "不支持的格式 (.%@)", "Format non pris en charge (.%@)", "Formato no compatible (.%@)"],
        "View": ["보기", "表示", "视图", "Affichage", "Vista"],
        "Volume": ["권 번호", "巻数", "卷号", "Tome", "Volumen"],
        "Volume numbers": ["권 번호", "巻数", "卷号", "Numéros de tome", "Números de volumen"],
        "Volumes at once: %d": ["동시에 변환할 권 수: %d", "同時に変換する冊数: %d", "同时转换卷数：%d", "Volumes en parallèle : %d", "Volúmenes a la vez: %d"],
        "Waiting": ["대기 중", "待機中", "等待中", "En attente", "En espera"],
        "White balance (fix yellowed paper)": ["화이트밸런스 (누런 종이 보정)", "ホワイトバランス（黄ばんだ紙を補正）", "白平衡（修正泛黄纸张）", "Balance des blancs (papier jauni)", "Balance de blancos (papel amarillento)"],
        "White balanced": ["화이트밸런스", "ホワイトバランス補正", "已校正白平衡", "Balance des blancs corrigée", "Balance de blancos corregido"],
        "Width": ["너비", "幅", "宽度", "Largeur", "Ancho"],
        "Writer": ["글", "原作", "作者", "Scénariste", "Guionista"],
        "Year": ["연도", "年", "年份", "Année", "Año"],
        "You can keep editing metadata. Changes are written when each volume finishes.": ["변환 중에도 메타데이터를 고칠 수 있어요. 각 권이 끝날 때 반영됩니다.", "変換中もメタデータを編集できます。各巻の完了時に反映されます。", "转换期间仍可编辑元数据，每卷完成时写入。", "Vous pouvez continuer à modifier les métadonnées. Elles sont écrites à la fin de chaque volume.", "Puedes seguir editando los metadatos. Se guardan al terminar cada volumen."],
        "compression method %d": ["압축 방식 %d", "圧縮方式 %d", "压缩方式 %d", "méthode de compression %d", "método de compresión %d"],
        "encrypted file": ["암호화된 파일", "暗号化されたファイル", "加密文件", "fichier chiffré", "archivo cifrado"],
        "image folders": ["이미지 폴더", "画像フォルダ", "图片文件夹", "dossiers d’images", "carpetas de imágenes"],
        "System default": ["시스템 설정", "システム設定", "跟随系统", "Langue du système", "Idioma del sistema"],
        "Kindle Scribe (2022, 2024)": ["Kindle Scribe (2022·2024년)", "Kindle Scribe (2022・2024年)", "Kindle Scribe (2022、2024年)", "Kindle Scribe (2022, 2024)", "Kindle Scribe (2022, 2024)"],
        "Kindle Scribe 3 / Scribe Colorsoft (2025)": ["Kindle Scribe 3 / Scribe Colorsoft (2025년)", "Kindle Scribe 3 / Scribe Colorsoft (2025年)", "Kindle Scribe 3 / Scribe Colorsoft (2025年)", "Kindle Scribe 3 / Scribe Colorsoft (2025)", "Kindle Scribe 3 / Scribe Colorsoft (2025)"],
        "Kindle Paperwhite 12th gen (2024, 7\")": ["Kindle Paperwhite 12세대 (2024년, 7\")", "Kindle Paperwhite 第12世代 (2024年, 7\")", "Kindle Paperwhite 第12代 (2024年, 7\")", "Kindle Paperwhite 12e gén. (2024, 7\")", "Kindle Paperwhite 12.ª gen. (2024, 7\")"],
        "Kindle Paperwhite 11th gen (2021, 6.8\")": ["Kindle Paperwhite 11세대 (2021년, 6.8\")", "Kindle Paperwhite 第11世代 (2021年, 6.8\")", "Kindle Paperwhite 第11代 (2021年, 6.8\")", "Kindle Paperwhite 11e gén. (2021, 6,8\")", "Kindle Paperwhite 11.ª gen. (2021, 6,8\")"],
        "Kindle Paperwhite 10th gen / Kindle": ["Kindle Paperwhite 10세대 / 기본 Kindle", "Kindle Paperwhite 第10世代 / Kindle", "Kindle Paperwhite 第10代 / Kindle", "Kindle Paperwhite 10e gén. / Kindle", "Kindle Paperwhite 10.ª gen. / Kindle"],
        "3:4 (most e-ink readers)": ["3:4 (대부분의 e잉크)", "3:4（多くの電子ペーパー端末）", "3:4（多数墨水屏）", "3:4 (la plupart des liseuses)", "3:4 (la mayoría de e-readers)"],
        "9:16 (phones)": ["9:16 (휴대폰)", "9:16（スマートフォン）", "9:16（手机）", "9:16 (téléphones)", "9:16 (teléfonos)"],
        "Add before the first page": ["첫 페이지 앞에 추가", "最初のページの前に追加", "添加到第一页之前", "Ajouter avant la première page", "Añadir antes de la primera página"],
        "Apply": ["적용", "適用", "应用", "Appliquer", "Aplicar"],
        "Clarity": ["선명도 (클래리티)", "明瞭度", "清晰度", "Clarté", "Claridad"],
        "Contrast": ["대비", "コントラスト", "对比度", "Contraste", "Contraste"],
        "Covers found: %d. No cover for:": ["표지 %d개를 찾았습니다. 표지를 못 찾은 권:", "表紙が %d 件見つかりました。表紙が見つからなかった巻:", "找到 %d 张封面。未找到封面：", "Couvertures trouvées : %d. Aucune couverture pour :", "Portadas encontradas: %d. Sin portada para:"],
        "Don't use online covers": ["온라인 표지 사용 안 함", "オンライン表紙を使わない", "不使用在线封面", "Ne pas utiliser les couvertures en ligne", "No usar portadas en línea"],
        "Downloading cover: %@": ["표지 받는 중: %@", "表紙をダウンロード中: %@", "正在下载封面：%@", "Téléchargement de la couverture : %@", "Descargando portada: %@"],
        "English": ["영어", "英語", "英语", "Anglais", "Inglés"],
        "Remove scan shadows": ["스캔 그림자 없애기", "スキャンの影を除去", "去除扫描阴影", "Supprimer les ombres de numérisation", "Quitar sombras del escaneo"],
        "Remove page numbers and scan marks": ["쪽번호·스캔 흔적 정리", "ページ番号とスキャン跡を除去", "去除页码和扫描痕迹", "Supprimer numéros de page et traces de scan", "Quitar números de página y marcas de escaneo"],
        "Find Online…": ["온라인에서 찾기…", "オンラインで検索…", "在线查找…", "Rechercher en ligne…", "Buscar en línea…"],
        "Find metadata and covers online": ["온라인에서 메타데이터와 표지 찾기", "メタデータと表紙をオンラインで検索", "在线查找元数据和封面", "Rechercher métadonnées et couvertures en ligne", "Buscar metadatos y portadas en línea"],
        "Get covers (per volume when available)": ["표지 가져오기 (가능하면 권별 표지)", "表紙を取得（可能なら巻ごと）", "获取封面（尽可能按卷）", "Récupérer les couvertures (par tome si possible)", "Obtener portadas (por volumen si es posible)"],
        "Korean": ["한국어", "韓国語", "韩语", "Coréen", "Coreano"],
        "Lighting evened": ["조명 균일화", "明るさムラ補正", "光照已均匀", "Éclairage uniformisé", "Iluminación uniformizada"],
        "Looking for covers…": ["표지 찾는 중…", "表紙を検索中…", "正在查找封面…", "Recherche des couvertures…", "Buscando portadas…"],
        "Match tone across the whole volume": ["권 전체 톤 맞추기", "巻全体のトーンを揃える", "统一整卷色调", "Harmoniser le ton sur tout le volume", "Igualar el tono en todo el volumen"],
        "No results yet": ["아직 결과가 없습니다", "まだ結果がありません", "暂无结果", "Aucun résultat pour l’instant", "Aún no hay resultados"],
        "Online cover": ["온라인 표지", "オンライン表紙", "在线封面", "Couverture en ligne", "Portada en línea"],
        "Online covers: %d": ["온라인 표지: %d", "オンライン表紙: %d", "在线封面：%d", "Couvertures en ligne : %d", "Portadas en línea: %d"],
        "Kakao Books": ["카카오 책", "Kakao 書籍", "Kakao 图书", "Kakao Livres", "Kakao Libros"],
        "Korean editions: each volume's title, publisher, date and cover": ["국내 출간본: 권마다 제목·출판사·출간일·표지", "韓国の刊行版: 巻ごとのタイトル・出版社・発売日・表紙", "韩国出版版本：每卷的书名、出版社、日期和封面", "Éditions coréennes : titre, éditeur, date et couverture de chaque tome", "Ediciones coreanas: título, editorial, fecha y portada de cada tomo"],
        "Enter your Kakao REST API key first.": ["먼저 카카오 REST API 키를 입력하세요.", "先に Kakao の REST API キーを入力してください。", "请先输入 Kakao REST API 密钥。", "Saisissez d’abord votre clé API REST Kakao.", "Introduce primero tu clave de API REST de Kakao."],
        "Kakao did not accept the REST API key. Check the key in Kakao Developers.": ["카카오가 REST API 키를 받지 않았어요. Kakao Developers에서 키를 확인하세요.", "Kakao が REST API キーを受け付けませんでした。Kakao Developers でキーを確認してください。", "Kakao 不接受此 REST API 密钥。请在 Kakao Developers 中检查。", "Kakao n’a pas accepté la clé API REST. Vérifiez-la dans Kakao Developers.", "Kakao no aceptó la clave de API REST. Revísala en Kakao Developers."],
        "Kakao REST API key": ["카카오 REST API 키", "Kakao REST API キー", "Kakao REST API 密钥", "Clé API REST Kakao", "Clave de API REST de Kakao"],
        "Save": ["저장", "保存", "保存", "Enregistrer", "Guardar"],
        "Get a key": ["키 발급받기", "キーを取得", "获取密钥", "Obtenir une clé", "Obtener una clave"],
        "Free. Make an app in Kakao Developers and copy its REST API key. It is kept in your keychain.": ["무료예요. Kakao Developers에서 앱을 만들고 REST API 키를 복사해 넣으세요. 키는 키체인에 보관돼요.", "無料です。Kakao Developers でアプリを作り、REST API キーを貼り付けてください。キーはキーチェーンに保存されます。", "免费。在 Kakao Developers 创建应用并粘贴 REST API 密钥，密钥保存在钥匙串中。", "Gratuit. Créez une app dans Kakao Developers et collez sa clé API REST. Elle est gardée dans votre trousseau.", "Gratis. Crea una app en Kakao Developers y pega su clave de API REST. Se guarda en tu llavero."],
        "Looking up each volume…": ["권마다 정보를 찾는 중…", "巻ごとに検索中…", "正在逐卷查找…", "Recherche de chaque tome…", "Buscando cada tomo…"],
        "Online book info": ["온라인 책 정보", "オンラインの書籍情報", "在线图书信息", "Infos de livre en ligne", "Información del libro en línea"],
        "Kakao REST API key saved": ["카카오 REST API 키 저장됨", "Kakao REST API キー保存済み", "已保存 Kakao REST API 密钥", "Clé API REST Kakao enregistrée", "Clave de API REST de Kakao guardada"],
        "Change": ["변경", "変更", "更改", "Modifier", "Cambiar"],
        "Only your search words are sent.": ["검색어만 전송됩니다.", "送信されるのは検索語だけです。", "只会发送搜索词。", "Seuls vos mots de recherche sont envoyés.", "Solo se envían tus palabras de búsqueda."],
        "Original (Japanese etc.)": ["원어 (일본어 등)", "原語（日本語など）", "原文（日文等）", "Original (japonais, etc.)", "Original (japonés, etc.)"],
        "Overwrite fields that already have a value": ["이미 값이 있는 항목도 덮어쓰기", "入力済みの項目も上書き", "覆盖已有值的字段", "Remplacer les champs déjà remplis", "Sobrescribir campos que ya tienen valor"],
        "Per-volume covers and Korean titles": ["권별 표지와 한국어 제목", "巻ごとの表紙と韓国語タイトル", "按卷封面和韩文标题", "Couvertures par tome et titres coréens", "Portadas por volumen y títulos en coreano"],
        "Published editions: publisher and year": ["출간본 정보: 출판사와 연도", "刊行版の情報: 出版社と年", "出版信息：出版社和年份", "Éditions publiées : éditeur et année", "Ediciones publicadas: editorial y año"],
        "Replace the first page": ["첫 페이지를 교체", "最初のページを置き換える", "替换第一页", "Remplacer la première page", "Reemplazar la primera página"],
        "Romanized": ["로마자", "ローマ字", "罗马字", "Romanisé", "Romanizado"],
        "Search": ["검색", "検索", "搜索", "Rechercher", "Buscar"],
        "Series info for Japanese, Korean and Chinese comics": ["일본·한국·중국 만화의 시리즈 정보", "日本・韓国・中国の漫画のシリーズ情報", "日韩中漫画的系列信息", "Infos de série pour mangas, manhwas et manhuas", "Información de series de manga, manhwa y manhua"],
        "Series or book title": ["시리즈 또는 책 제목", "シリーズ名または書名", "系列名或书名", "Série ou titre du livre", "Serie o título del libro"],
        "The server answered with error %d": ["서버가 오류 %d로 응답했습니다", "サーバーがエラー %d を返しました", "服务器返回错误 %d", "Le serveur a répondu avec l’erreur %d", "El servidor respondió con el error %d"],
        "Title language": ["제목 언어", "タイトルの言語", "标题语言", "Langue du titre", "Idioma del título"],
        "Tone": ["톤", "トーン", "色调", "Tons", "Tono"],
        "Tone matched to volume": ["권 톤에 맞춤", "巻のトーンに合わせた", "已匹配整卷色调", "Ton harmonisé avec le volume", "Tono igualado al volumen"],
        "Unexpected answer from the server": ["서버 응답을 이해할 수 없습니다", "サーバーから予期しない応答がありました", "服务器返回了意外的内容", "Réponse inattendue du serveur", "Respuesta inesperada del servidor"],
        "Check Again": ["다시 확인", "再確認", "重新检查", "Vérifier à nouveau", "Comprobar de nuevo"],
        "Download Kindle Previewer 3": ["Kindle Previewer 3 다운로드", "Kindle Previewer 3 をダウンロード", "下载 Kindle Previewer 3", "Télécharger Kindle Previewer 3", "Descargar Kindle Previewer 3"],
        "Fill the screen (trim edges slightly)": ["화면 꽉 채우기 (가장자리 약간 자름)", "画面いっぱいに表示（端を少しカット）", "填满屏幕（略微裁切边缘）", "Remplir l’écran (rogner légèrement les bords)", "Llenar la pantalla (recortar un poco los bordes)"],
        "Fit inside the screen (no padding)": ["화면 안에 맞춤 (여백 생김)", "画面内に収める（余白あり）", "适应屏幕（会有留白）", "Ajuster à l’écran (sans remplissage)", "Ajustar a la pantalla (sin relleno)"],
        "For Kobo, BOOX and comic reader apps. Kindle and Supernote cannot open CBZ.": ["Kobo, BOOX, 만화 뷰어 앱용입니다. Kindle과 Supernote는 CBZ를 열지 못합니다.", "Kobo、BOOX、漫画ビューアアプリ向けです。Kindle と Supernote は CBZ を開けません。", "适用于 Kobo、BOOX 和漫画阅读应用。Kindle 和 Supernote 无法打开 CBZ。", "Pour Kobo, BOOX et les applis de lecture BD. Kindle et Supernote ne lisent pas le CBZ.", "Para Kobo, BOOX y apps de cómics. Kindle y Supernote no abren CBZ."],
        "For Kobo, BOOX, Supernote and Apple Books. Kindle cannot open EPUB over USB.": ["Kobo, BOOX, Supernote, Apple Books용입니다. Kindle은 USB로 넣은 EPUB을 열지 못합니다.", "Kobo、BOOX、Supernote、Apple Books 向けです。Kindle は USB で転送した EPUB を開けません。", "适用于 Kobo、BOOX、Supernote 和 Apple Books。Kindle 无法打开通过 USB 传输的 EPUB。", "Pour Kobo, BOOX, Supernote et Apple Books. Kindle ne lit pas l’EPUB copié par USB.", "Para Kobo, BOOX, Supernote y Apple Books. Kindle no abre EPUB copiados por USB."],
        "Kindle output needs the free Kindle Previewer 3 app from Amazon (it contains kindlegen).": ["Kindle 형식으로 만들려면 Amazon의 무료 앱 Kindle Previewer 3가 필요합니다 (kindlegen 포함).", "Kindle 形式には Amazon の無料アプリ Kindle Previewer 3 が必要です（kindlegen を含む）。", "Kindle 格式需要 Amazon 的免费应用 Kindle Previewer 3（内含 kindlegen）。", "La sortie Kindle nécessite l’app gratuite Kindle Previewer 3 d’Amazon (elle contient kindlegen).", "La salida Kindle necesita la app gratuita Kindle Previewer 3 de Amazon (incluye kindlegen)."],
        "Kindle shows PDFs with its own margins. For Kindle, use the Kindle format.": ["Kindle은 PDF를 자체 여백과 함께 보여 줍니다. Kindle에는 Kindle 형식을 쓰세요.", "Kindle は PDF を独自の余白付きで表示します。Kindle には Kindle 形式を使ってください。", "Kindle 显示 PDF 时会加上自己的边距。Kindle 请使用 Kindle 格式。", "Kindle affiche les PDF avec ses propres marges. Pour Kindle, utilisez le format Kindle.", "Kindle muestra los PDF con sus propios márgenes. Para Kindle, usa el formato Kindle."],
        "Screen size with white margins": ["화면 크기에 맞추고 흰 여백 추가", "画面サイズに合わせ白い余白を追加", "按屏幕尺寸并添加白边", "Taille de l’écran avec marges blanches", "Tamaño de pantalla con márgenes blancos"],
        "Trim at most": ["최대 자를 양", "最大カット量", "最多裁切", "Rognage maximal", "Recorte máximo"],
        "kindlegen could not build the book: %@": ["kindlegen이 책을 만들지 못했습니다: %@", "kindlegen で本を作成できませんでした: %@", "kindlegen 无法生成图书：%@", "kindlegen n’a pas pu créer le livre : %@", "kindlegen no pudo crear el libro: %@"],
        "Best quality": ["최고 화질", "最高画質", "最佳画质", "Qualité maximale", "Máxima calidad"],
        "Balanced": ["균형", "バランス", "均衡", "Équilibré", "Equilibrado"],
        "Smaller files": ["작은 파일", "小さいファイル", "较小文件", "Fichiers plus légers", "Archivos más pequeños"],
        "Smallest files": ["가장 작은 파일", "最小ファイル", "最小文件", "Fichiers les plus légers", "Archivos mínimos"],
        "Custom JPEG quality": ["JPEG 품질 직접 지정", "JPEG 品質を指定", "自定义 JPEG 质量", "Qualité JPEG personnalisée", "Calidad JPEG personalizada"],
        "File size": ["파일 용량", "ファイルサイズ", "文件大小", "Taille des fichiers", "Tamaño de archivo"],
        "Image quality": ["이미지 화질", "画質", "图像质量", "Qualité d’image", "Calidad de imagen"],
        "Limit size per volume": ["권당 용량 제한", "1 冊あたりのサイズを制限", "限制每卷大小", "Limiter la taille par volume", "Limitar tamaño por volumen"],
        "At most %d MB per volume": ["권당 최대 %d MB", "1 冊あたり最大 %d MB", "每卷最多 %d MB", "%d Mo maximum par volume", "Máximo %d MB por volumen"],
        "Pages that would go over the limit are saved at lower quality.": ["제한을 넘을 것 같은 페이지는 화질을 낮춰 저장합니다.", "上限を超えそうなページは画質を下げて保存します。", "可能超出上限的页面会以较低画质保存。", "Les pages qui dépasseraient la limite sont enregistrées en qualité réduite.", "Las páginas que superarían el límite se guardan con menor calidad."],
        "Grey levels": ["회색 단계", "グレーの階調", "灰度级数", "Niveaux de gris conservés", "Niveles de gris"],
        "All (256)": ["전체 (256)", "すべて (256)", "全部 (256)", "Tous (256)", "Todos (256)"],
        "16 (e-ink screens)": ["16 (e-ink 화면)", "16 (E Ink 画面)", "16 (墨水屏)", "16 (écrans e-ink)", "16 (pantallas e-ink)"],
        "Grayscale pages only. E-ink screens show 16 levels, so 16 looks the same on the reader and makes files smaller.": ["흑백 페이지에만 적용됩니다. e-ink 화면은 16단계만 표시하므로 16으로 줄여도 리더에서는 똑같이 보이고 파일은 작아집니다.", "グレースケールのページのみ。E Ink 画面は 16 階調なので、16 にしてもリーダーでの見た目は同じでファイルが小さくなります。", "仅适用于灰度页面。墨水屏只显示 16 级灰度，设为 16 在阅读器上看起来相同，文件更小。", "Pages en niveaux de gris uniquement. Les écrans e-ink affichent 16 niveaux : avec 16, le rendu est identique sur la liseuse et les fichiers sont plus légers.", "Solo páginas en escala de grises. Las pantallas e-ink muestran 16 niveles, así que con 16 se ve igual en el lector y los archivos son más pequeños."],
        "This page %@ · volume ≈ %@": ["이 페이지 %@ · 권 예상 ≈ %@", "このページ %@ · 1 冊 ≈ %@", "本页 %@ · 整卷约 %@", "Cette page %@ · volume ≈ %@", "Esta página %@ · volumen ≈ %@"],
        "Estimated from the page shown. Pages with more detail are larger.": ["보이는 페이지로 추정한 값입니다. 그림이 복잡한 페이지는 더 큽니다.", "表示中のページからの推定です。描き込みの多いページは大きくなります。", "根据当前页面估算。细节多的页面会更大。", "Estimation à partir de la page affichée. Les pages plus détaillées sont plus lourdes.", "Estimado a partir de la página mostrada. Las páginas con más detalle ocupan más."],
        "≈ %@": ["≈ %@", "≈ %@", "约 %@", "≈ %@", "≈ %@"],
        "So far %@": ["지금까지 %@", "これまで %@", "目前 %@", "Jusqu’ici %@", "Hasta ahora %@"],
        "Done · %@": ["완료 · %@", "完了 · %@", "完成 · %@", "Terminé · %@", "Listo · %@"],
        "AZW3 with Kindle fixed layout: full screen, no margins, shown as a book with its cover. Copy it to the Kindle's documents folder over USB. No extra apps needed.": ["Kindle 고정 레이아웃 AZW3: 여백 없이 전체 화면으로 보이고, 표지가 있는 책으로 표시됩니다. USB로 Kindle의 documents 폴더에 복사하세요. 다른 앱은 필요 없습니다.", "Kindle 固定レイアウトの AZW3: 余白なしの全画面で、表紙付きの本として表示されます。USB で Kindle の documents フォルダにコピーしてください。追加アプリは不要です。", "Kindle 固定版式 AZW3：全屏无边距，以带封面的图书显示。请通过 USB 复制到 Kindle 的 documents 文件夹。无需其他应用。", "AZW3 en mise en page fixe Kindle : plein écran, sans marges, affiché comme un livre avec sa couverture. Copiez-le par USB dans le dossier documents du Kindle. Aucune autre app nécessaire.", "AZW3 con diseño fijo de Kindle: pantalla completa, sin márgenes y se muestra como libro con portada. Cópialo por USB a la carpeta documents del Kindle. No necesita otras apps."],
        "MOBI made by Amazon's kindlegen. Use this if a Kindle does not open the AZW3 file.": ["Amazon kindlegen으로 만든 MOBI입니다. Kindle에서 AZW3 파일이 열리지 않을 때 사용하세요.", "Amazon の kindlegen で作る MOBI です。Kindle で AZW3 が開けない場合に使ってください。", "由 Amazon kindlegen 生成的 MOBI。如果 Kindle 无法打开 AZW3 文件，请使用此格式。", "MOBI créé par kindlegen d’Amazon. À utiliser si un Kindle n’ouvre pas le fichier AZW3.", "MOBI creado con kindlegen de Amazon. Úsalo si un Kindle no abre el archivo AZW3."],
        "Advanced settings": ["고급 설정", "詳細設定", "高级设置", "Réglages avancés", "Ajustes avanzados"],
        "Book Info": ["책 정보", "本の情報", "图书信息", "Infos du livre", "Información del libro"],
        "Check the preview, then click Convert": ["미리보기를 확인하고 '변환'을 누르세요", "プレビューを確認して「変換」をクリック", "查看预览，然后点击“转换”", "Vérifiez l’aperçu, puis cliquez sur Convertir", "Revisa la vista previa y haz clic en Convertir"],
        "Choose your reading device and file format on the right": ["오른쪽에서 읽을 기기와 저장 형식을 고르세요", "右側で端末と保存形式を選ぶ", "在右侧选择阅读设备和文件格式", "Choisissez votre liseuse et le format à droite", "Elige tu dispositivo y el formato a la derecha"],
        "Convert": ["변환", "変換", "转换", "Convertir", "Convertir"],
        "Convert %d Selected": ["선택한 %d권 변환", "選択した %d 冊を変換", "转换所选 %d 卷", "Convertir les %d sélectionnés", "Convertir %d seleccionados"],
        "Convert All": ["모두 변환", "すべて変換", "全部转换", "Tout convertir", "Convertir todo"],
        "Convert All (%d)": ["모두 변환 (%d)", "すべて変換 (%d)", "全部转换 (%d)", "Tout convertir (%d)", "Convertir todo (%d)"],
        "Convert All…": ["모두 변환…", "すべて変換…", "全部转换…", "Tout convertir…", "Convertir todo…"],
        "Convert Selected…": ["선택한 권 변환…", "選択した本を変換…", "转换所选…", "Convertir la sélection…", "Convertir selección…"],
        "Convert every volume (⌘E)": ["모든 권 변환 (⌘E)", "すべての本を変換 (⌘E)", "转换所有卷 (⌘E)", "Convertir tous les volumes (⌘E)", "Convertir todos los volúmenes (⌘E)"],
        "Device": ["기기", "端末", "设备", "Appareil", "Dispositivo"],
        "Click Add Files, or drop comic files or folders on the left": ["'파일 추가'를 누르거나 왼쪽에 만화 파일·폴더를 끌어다 놓으세요", "「ファイルを追加」をクリックするか、左側に漫画ファイルやフォルダをドロップ", "点击“添加文件”，或将漫画文件或文件夹拖到左侧", "Cliquez sur Ajouter des fichiers, ou déposez des fichiers ou dossiers de BD à gauche", "Haz clic en Añadir archivos o arrastra archivos o carpetas de cómics a la izquierda"],
        "Drop comic files or folders on the left": ["왼쪽에 만화 파일이나 폴더를 끌어다 놓으세요", "左側に漫画ファイルやフォルダをドロップ", "将漫画文件或文件夹拖到左侧", "Déposez des fichiers ou dossiers de BD à gauche", "Arrastra archivos o carpetas de cómics a la izquierda"],
        "Get started": ["시작하기", "はじめに", "开始使用", "Pour commencer", "Para empezar"],
        "Output": ["저장", "出力", "输出", "Sortie", "Salida"],
        "Quality and size": ["화질과 용량", "画質とサイズ", "画质与大小", "Qualité et taille", "Calidad y tamaño"],
        "Recommended for this device: %@": ["이 기기 추천 형식: %@", "この端末のおすすめ: %@", "此设备推荐：%@", "Recommandé pour cet appareil : %@", "Recomendado para este dispositivo: %@"],
        "Save as": ["저장 형식", "保存形式", "保存格式", "Format d’enregistrement", "Guardar como"],
        "Saves as %@ for %@": ["%@ 형식 · %@용", "%@ 形式 · %@ 向け", "%@ 格式 · 适用于 %@", "En %@ pour %@", "Como %@ para %@"],
        "Scan cleanup, tone, page fit and file size limit. The defaults suit most scans.": ["스캔 보정, 톤, 화면 맞춤, 용량 제한. 대부분의 스캔은 기본값으로 충분해요.", "スキャン補正、トーン、画面合わせ、サイズ上限。ほとんどのスキャンは既定値で十分です。", "扫描修正、色调、页面适配和大小上限。大多数扫描用默认值即可。", "Nettoyage, tons, ajustement des pages et limite de taille. Les réglages par défaut conviennent à la plupart des scans.", "Limpieza, tono, ajuste de página y límite de tamaño. Los valores por defecto sirven para la mayoría de escaneos."],
        "Settings": ["설정", "設定", "设置", "Réglages", "Ajustes"],
        "Use %@": ["%@ 사용", "%@ を使う", "使用 %@", "Utiliser %@", "Usar %@"],
        "%@ · shown in e-ink greys": ["%@ · e-ink 회색으로 표시", "%@ · E Ink のグレーで表示", "%@ · 以墨水屏灰度显示", "%@ · affiché en gris e-ink", "%@ · mostrado en grises e-ink"],
        "EPUB for Kobo's fast comic reader. Copy it to the Kobo over USB; it keeps the .kepub.epub ending.": ["Kobo의 빠른 만화 보기용 EPUB입니다. USB로 Kobo에 복사하세요. 파일 끝의 .kepub.epub는 그대로 두세요.", "Kobo の高速コミックリーダー用 EPUB です。USB で Kobo にコピーしてください。末尾の .kepub.epub はそのままにします。", "适用于 Kobo 快速漫画阅读的 EPUB。请通过 USB 复制到 Kobo，保留 .kepub.epub 后缀。", "EPUB pour le lecteur BD rapide de Kobo. Copiez-le par USB sur la Kobo en gardant l’extension .kepub.epub.", "EPUB para el lector de cómics rápido de Kobo. Cópialo por USB al Kobo y conserva la terminación .kepub.epub."],
        "Keep as one page": ["한 쪽으로 그대로 두기", "1 ページのまま", "保持为一页", "Garder en une page", "Mantener como una página"],
        "Kindle does not group copied books by series. The title starts with the series and volume number (“Series 01”) so the library lists them in order.": ["Kindle은 USB로 넣은 책을 시리즈로 묶어 주지 않습니다. 제목을 시리즈 이름과 권 번호로 시작하게 해서(“시리즈 01”) 서재에서 순서대로 보이게 합니다.", "Kindle はコピーした本をシリーズでまとめません。タイトルをシリーズ名と巻数（「シリーズ 01」）で始めて、ライブラリで順番に並ぶようにします。", "Kindle 不会按系列归类复制进去的书。标题以系列名和卷号开头（“系列 01”），书库中就会按顺序排列。", "Le Kindle ne regroupe pas par série les livres copiés. Le titre commence par la série et le numéro (« Série 01 ») pour que la bibliothèque les classe dans l’ordre.", "Kindle no agrupa por serie los libros copiados. El título empieza por la serie y el número («Serie 01») para que la biblioteca los ordene."],
        "On Device": ["기기에서 보기", "端末で表示", "设备上预览", "Sur l’appareil", "En el dispositivo"],
        "Rotate to fill the screen": ["돌려서 화면 가득", "回転して画面いっぱいに", "旋转后铺满屏幕", "Pivoter pour remplir l’écran", "Girar para llenar la pantalla"],
        "Rotated, then split": ["돌린 한 장 + 나눈 두 쪽", "回転 1 枚 + 分割 2 ページ", "旋转整页 + 拆分两页", "Pivotée, puis coupée", "Girada y después dividida"],
        "Sort volumes in series order on Kindle": ["Kindle에서 시리즈 순서대로 정렬", "Kindle でシリーズ順に並べる", "在 Kindle 上按系列顺序排列", "Classer les volumes par série sur Kindle", "Ordenar por serie en Kindle"],
        "Split into two pages": ["두 쪽으로 나누기", "2 ページに分割", "拆分为两页", "Couper en deux pages", "Dividir en dos páginas"],
        "Spread rotated": ["펼침면 회전", "見開きを回転", "跨页已旋转", "Double page pivotée", "Doble página girada"],
        "Two-page spreads": ["펼침면 (두 쪽 그림)", "見開き", "跨页", "Doubles pages", "Páginas dobles"],
    ]
}

/// Localized string. English text is the key.
func L(_ key: String) -> String { L10n.lookup(key) }

/// Localized format string.
func L(_ key: String, _ args: CVarArg...) -> String {
    String(format: L10n.lookup(key), locale: Locale(identifier: L10n.current.localeID), arguments: args)
}
